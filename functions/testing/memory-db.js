/**
 * Compares a stored value with a filter value the way Firestore does for
 * the operators the fake supports.
 * @param {*} actual the stored field
 * @param {string} op one of ==, array-contains, > or <
 * @param {*} expected the filter value
 * @return {boolean} whether the doc passes the filter
 */
function passes(actual, op, expected) {
  if (op === "==") return actual === expected;
  if (op === "array-contains") {
    return Array.isArray(actual) && actual.includes(expected);
  }
  if (typeof actual !== "number" || typeof expected !== "number") return false;
  return op === ">" ? actual > expected : actual < expected;
}

/**
 * An in-memory Firestore with the reads, queries, writes, batches and
 * transactions the functions use. Transactions run one after another, as
 * Firestore's locks make them.
 * @param {object} docs path to data
 * @return {object} the fake Firestore, with its store
 */
function memoryDb(docs) {
  const store = new Map(Object.entries(docs));
  let autoId = 0;
  const snap = (ref) => {
    const value = store.get(ref.path);
    return {exists: value !== undefined, id: ref.id, ref, data: () => value};
  };
  const children = (path) => [...store.keys()]
      .filter((key) => key.startsWith(`${path}/`) &&
        !key.slice(path.length + 1).includes("/"));
  const inGroup = (name) => [...store.keys()].filter((key) => {
    const parts = key.split("/");
    return parts.length % 2 === 0 && parts[parts.length - 2] === name;
  });
  const query = (source, filters = [], order = null, max = Infinity) => {
    const next = (f, o, m) => query(source, f, o, m);
    const run = () => {
      const keys = source.group ? inGroup(source.group) :
        children(source.path);
      let docs = keys.map((key) => snap(docRef(key)))
          .filter((s) => filters.every(([field, op, value]) =>
            passes(s.data()[field], op, value)));
      if (order) {
        const [field, dir] = order;
        docs = docs.sort((a, b) => (a.data()[field] - b.data()[field]) *
          (dir === "desc" ? -1 : 1));
      }
      docs = docs.slice(0, max);
      return {docs, size: docs.length};
    };
    return {
      isQuery: true,
      where: (field, op, value) =>
        next([...filters, [field, op, value]], order, max),
      orderBy: (field, dir = "asc") => next(filters, [field, dir], max),
      limit: (n) => next(filters, order, n),
      select: () => next(filters, order, max),
      count: () => ({
        get: async () => ({data: () => ({count: run().size})}),
      }),
      run,
      get: async () => run(),
    };
  };
  const collectionRef = (path) => ({
    ...query({path}),
    doc: (id) => docRef(`${path}/${id || `auto${String(++autoId)
        .padStart(16, "0")}`}`),
  });
  const write = {
    set: (ref, value, options) => {
      store.set(ref.path, options && options.merge ?
        {...(store.get(ref.path) || {}), ...value} : value);
    },
    update: (ref, fields) => {
      if (!store.has(ref.path)) throw new Error(`NOT_FOUND: ${ref.path}`);
      store.set(ref.path, {...store.get(ref.path), ...fields});
    },
    delete: (ref) => store.delete(ref.path),
  };
  const docRef = (path) => {
    const parts = path.split("/");
    const parentPath = parts.slice(0, -1).join("/");
    return {
      path,
      id: parts[parts.length - 1],
      parent: {
        id: parts[parts.length - 2],
        path: parentPath,
        parent: parts.length > 2 ? docRef(parts.slice(0, -2).join("/")) : null,
      },
      get: async () => snap(docRef(path)),
      set: async (value, options) => write.set(docRef(path), value, options),
      update: async (fields) => write.update(docRef(path), fields),
      delete: async () => write.delete(docRef(path)),
      collection: (name) => collectionRef(`${path}/${name}`),
    };
  };
  const tx = {
    get: async (target) => target.isQuery ? target.run() : snap(target),
    ...write,
  };
  let queue = Promise.resolve();
  return {
    store,
    doc: docRef,
    collection: collectionRef,
    collectionGroup: (name) => query({group: name}),
    getAll: async (...refs) => refs.map(snap),
    batch: () => {
      const ops = [];
      const add = (op) => (...args) => {
        ops.push(() => write[op](...args));
        return batch;
      };
      const batch = {
        set: add("set"),
        update: add("update"),
        delete: add("delete"),
        commit: async () => ops.splice(0).forEach((op) => op()),
      };
      return batch;
    },
    runTransaction: (fn) => {
      const result = queue.then(() => fn(tx));
      queue = result.catch(() => {});
      return result;
    },
    recursiveDelete: async (ref) => {
      for (const key of [...store.keys()]) {
        if (key === ref.path || key.startsWith(`${ref.path}/`)) {
          store.delete(key);
        }
      }
    },
  };
}

module.exports = {memoryDb};
