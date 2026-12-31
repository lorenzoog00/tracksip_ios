const {test} = require("node:test");
const assert = require("node:assert/strict");
const {Timestamp, FieldValue} = require("firebase-admin/firestore");
const {
  postNightPhoto, deleteNightPhoto, deletePhotosOfDeletedNight,
  deletePhotosOfDeletedEndedCopy, deletePhotosOfNight, deleteAllPhotos,
  sweepNightPhotos, reportedPost, isWarmUp, warmUp, traceOf,
  MAX_TRACE_CHARS,
} = require("./night-photos");

const JPEG = Buffer.concat([
  Buffer.from([0xff, 0xd8, 0xff, 0xe0]),
  Buffer.alloc(2000, 7),
]);
const INSET = Buffer.concat([
  Buffer.from([0xff, 0xd8, 0xff, 0xe0]),
  Buffer.alloc(500, 9),
]);
const b64 = (buf) => buf.toString("base64");
const CLEAN = {adult: "UNLIKELY", violence: "VERY_UNLIKELY", racy: "POSSIBLE"};
const NOW = 1800000000000;
const S = NOW - 3600000;
const HOUR = 3600000;
const PID = "AbCdEfGhIjKlMnOpQrSt";
const COUNTER = `night_photos/u/nights/${S}`;
const PHOTO = `${COUNTER}/photos/${PID}`;
const TOMB = `${COUNTER}/deleted/${PID}`;
// The caller's own doc: the gap between attempts and the 24 h attempt cap.
const USER = "night_photos/u";
const RESERVED = [COUNTER, USER];
// The caller's doc with its TTL in ms, for deepEqual.
const userOf = (db) => {
  const user = db.data[USER];
  return user && {...user, expires_at: user.expires_at &&
    user.expires_at.toMillis()};
};
// The caller's doc after one attempt at NOW in a new window: TTL'd 48 h
// after the window started.
const FIRST_ATTEMPT = {last_at: NOW, window_start: NOW, window_attempts: 1,
  expires_at: NOW + 48 * HOUR};
const ENDED = `shared_nights/u/ended/${S}`;
const MIN = 60000;
const IMMUTABLE = "private, max-age=31536000, immutable";
// Stand-ins for the feed copies: sharp can't read the fake JPEGs above, and
// the real copies are checked in feed-photos.test.js.
const MAIN_FEED = Buffer.from("main feed copy");
const INSET_FEED = Buffer.from("inset feed copy");
const PREVIEW = Buffer.from("preview").toString("base64");
const fakeFeed = async ({inset}) => ({
  mainFeed: MAIN_FEED, insetFeed: inset ? INSET_FEED : null, preview: PREVIEW,
});
// Every file of post PID, in the order a removal deletes them.
const POST_FILES = ["main", "inset", "main_feed", "inset_feed"]
    .map((kind) => `night_photos/u/${S}/${PID}_${kind}.jpg`);

/**
 * The collection group and batch parts of a fake Firestore: a group query
 * finds the seeded activity rows that pass its `==` filters, and a batch
 * records each delete and update in `calls`.
 * @param {object} opts
 * @param {Array} opts.rows seeded docs, each `{path, data}`
 * @param {Array} opts.calls where deletes are recorded
 * @param {Array} opts.groupQueries where each group query is recorded
 * @param {?Error} opts.groupError makes a group query reject with it
 * @return {object} `collectionGroup` and `batch` for a fake Firestore
 */
function groupParts({rows, calls, groupQueries, groupError}) {
  return {
    collectionGroup: (name) => {
      const filters = [];
      const query = {
        where: (field, op, value) => {
          filters.push([field, op, value]);
          groupQueries.push([name, field, op, value]);
          return query;
        },
        get: async () => {
          if (groupError) throw groupError;
          return {
            docs: rows
                .filter(({path}) => path.split("/").slice(-2)[0] === name)
                .filter(({data}) => filters.every(([field, op, value]) =>
                  op === "==" && data[field] === value))
                .map(({path, data}) => ({
                  id: path.split("/").pop(),
                  ref: {path},
                  data: () => data,
                })),
          };
        },
      };
      return query;
    },
    batch: () => ({
      delete: (r) => calls.push({op: "delete", path: r.path}),
      update: (r) => calls.push({op: "update", path: r.path}),
      commit: async () => {},
    }),
  };
}

/**
 * A fake Firestore that keeps what is written, so a repeated call sees it.
 * @param {object} opts
 * @param {?object} opts.night shared_nights/u data, or null for none
 * @param {?object} opts.ended the ended copy of night S, or null for none
 * @param {?object} opts.counter the counter doc data, or null for none
 * @param {?object} opts.user night_photos/u data, or null for none
 * @param {?object} opts.photo the post doc data, or null for none
 * @param {?object} opts.tomb the photo's deletion tombstone, or null
 * @param {boolean} opts.deleting account_deletions/u exists
 * @param {boolean} opts.profile public_profiles/u exists
 * @param {object} opts.inTx docs (path to data, null for none) that read
 *     differently inside the transaction, as if written meanwhile
 * @param {Array} opts.rows activity rows `{path, data}` a group query finds
 * @param {?Error} opts.groupError makes every group query reject with it
 * @return {object} a recording fake Firestore
 */
function fakeDb({night, ended = null, counter = null, user = null,
  photo = null, tomb = null, deleting = false, profile = true, inTx = {},
  rows = [], groupError = null}) {
  const calls = [];
  const groupQueries = [];
  const data = {
    "shared_nights/u": night,
    [ENDED]: ended,
    [COUNTER]: counter,
    [USER]: user,
    [PHOTO]: photo,
    [TOMB]: tomb,
    "account_deletions/u": deleting ? {started_at: 1} : null,
    "public_profiles/u": profile ? {username: "uma"} : null,
  };
  const snap = (path, over = {}) => {
    const value = Object.hasOwn(over, path) ? over[path] : data[path];
    return {exists: value != null, data: () => value};
  };
  const ref = (path) => ({
    path,
    id: path.split("/").pop(),
    get: async () => snap(path),
    set: async (value) => {
      calls.push({op: "set", path, value});
      data[path] = value;
    },
    delete: async () => {
      calls.push({op: "delete", path});
      data[path] = null;
    },
  });
  const tx = {
    get: async (r) => snap(r.path, inTx),
    set: (r, value, options) => {
      calls.push({op: "tx.set", path: r.path, value, options});
      data[r.path] = options && options.merge ?
        {...(data[r.path] || {}), ...value} : value;
    },
  };
  // Firestore's locks make transactions on one doc run one after another.
  let queue = Promise.resolve();
  return {
    calls,
    groupQueries,
    ...groupParts({rows, calls, groupQueries, groupError}),
    data,
    doc: (path) => ref(path),
    runTransaction: (fn) => {
      const result = queue.then(() => fn(tx));
      queue = result.catch(() => {});
      return result;
    },
    recursiveDelete: async (r) => calls.push({op: "recursiveDelete", path: r.path}),
  };
}

/**
 * @return {object} a recording fake bucket
 */
function fakeBucket() {
  const calls = [];
  return {
    name: "demo.appspot.com",
    calls,
    file: (name) => ({
      save: async (buf, options) => calls.push({op: "save", name, buf, options}),
      delete: async (options) => calls.push({op: "delete", name, options}),
    }),
  };
}

const liveNight = () => ({
  started_at: S,
  expires_at: Timestamp.fromMillis(NOW + HOUR),
});

const baseData = () => ({
  photoId: PID,
  startedAt: S,
  takenAt: NOW - 1000,
  mainJpegBase64: b64(JPEG),
  insetJpegBase64: b64(INSET),
  drinkName: "Margarita",
  drinkIcon: "cocktail",
  drinkNumber: 3,
  bac: 0.061,
});

const run = (over = {}) => {
  const db = over.db || fakeDb({night: liveNight()});
  const bucket = over.bucket || fakeBucket();
  const checked = [];
  const verdict = over.safeSearch || (async () => CLEAN);
  const safeSearch = (buffer) => {
    checked.push(buffer);
    return verdict(buffer);
  };
  return {
    db,
    bucket,
    checked,
    promise: postNightPhoto({
      db,
      bucket,
      uid: "u",
      data: {...baseData(), ...over.data},
      safeSearch,
      feedPhotos: over.feedPhotos || fakeFeed,
      now: over.now || NOW,
    }),
  };
};

const rejectsWith = (promise, code, message) => assert.rejects(
    promise,
    (e) => e.code === code && (message === undefined || e.message === message),
);

test("posts both photos and their feed copies with token URLs and returns " +
    "the post", async () => {
  const {db, bucket, promise} = run();
  const post = await promise;
  const id = "AbCdEfGhIjKlMnOpQrSt";
  assert.deepEqual(bucket.calls.map((c) => c.name), POST_FILES);
  assert.deepEqual(bucket.calls.map((c) => c.buf),
      [JPEG, INSET, MAIN_FEED, INSET_FEED]);
  const tokens = new Set();
  for (const c of bucket.calls) {
    assert.equal(c.options.metadata.contentType, "image/jpeg");
    // No URL ever changes, so every file may be cached for good.
    assert.equal(c.options.metadata.cacheControl, IMMUTABLE);
    const token = c.options.metadata.metadata.firebaseStorageDownloadTokens;
    assert.match(token, /^[0-9a-f-]{36}$/);
    tokens.add(token);
  }
  assert.equal(tokens.size, 4, "each file has its own token");
  assert.equal(post.id, id);
  assert.equal(post.started_at, S);
  assert.equal(post.taken_at, NOW - 1000);
  assert.ok(post.main_url.includes("token="));
  assert.ok(post.inset_url.includes("token="));
  assert.ok(post.main_feed_url.includes(
      encodeURIComponent(`${id}_main_feed.jpg`)));
  assert.ok(post.inset_feed_url.includes(
      encodeURIComponent(`${id}_inset_feed.jpg`)));
  assert.ok(post.main_feed_url.includes("token="));
  assert.equal(post.preview, PREVIEW);
  assert.equal(post.drink_name, "Margarita");
  assert.equal(post.drink_icon, "cocktail");
  assert.equal(post.drink_number, 3);
  assert.equal(post.bac, 0.061);

  const photoSet = db.calls.find((c) => c.path.endsWith(`/photos/${id}`));
  assert.equal(photoSet.path, `night_photos/u/nights/${S}/photos/${id}`);
  assert.equal(photoSet.value.drink_number, 3);
  assert.equal(photoSet.value.bac, 0.061);
  assert.equal(photoSet.value.drink_name, "Margarita");
  assert.equal(photoSet.value.main_url, post.main_url);
  assert.equal(photoSet.value.main_feed_url, post.main_feed_url);
  assert.equal(photoSet.value.inset_url, post.inset_url);
  assert.equal(photoSet.value.inset_feed_url, post.inset_feed_url);
  assert.equal(photoSet.value.preview, PREVIEW);
  assert.equal(
      photoSet.value.expires_at.toMillis(), NOW + HOUR + 48 * HOUR);
  const counter = db.data[`night_photos/u/nights/${S}`];
  assert.equal(counter.count, 1);
  assert.equal(counter.attempts, 1);
  assert.equal("last_at" in counter, false);
  assert.deepEqual(userOf(db), FIRST_ATTEMPT);
  assert.equal(counter.expires_at.toMillis(), NOW + HOUR + 48 * HOUR);
});

test("no inset and no bac are stored as absent and returned as null",
    async () => {
      const {db, bucket, promise} = run({
        data: {
          insetJpegBase64: undefined,
          bac: undefined,
          drinkName: undefined,
          drinkIcon: undefined,
        },
      });
      const post = await promise;
      assert.deepEqual(bucket.calls.map((c) => c.name),
          [POST_FILES[0], POST_FILES[2]]);
      assert.equal(post.inset_url, null);
      assert.equal(post.inset_feed_url, null);
      assert.ok(post.main_feed_url);
      assert.equal(post.bac, null);
      assert.equal(post.drink_name, null);
      assert.equal(post.drink_icon, null);
      const photoSet = db.calls.find((c) => c.path.includes("/photos/"));
      for (const key of ["inset_url", "inset_feed_url", "bac", "drink_name",
        "drink_icon"]) {
        assert.ok(!(key in photoSet.value), key);
      }
    });

test("feed copies are made from the very bytes SafeSearch passed", async () => {
  const made = [];
  const {checked, promise} = run({
    feedPhotos: (images) => {
      made.push(images);
      return fakeFeed(images);
    },
  });
  await promise;
  assert.equal(made.length, 1);
  assert.equal(made[0].main, checked[0]);
  assert.equal(made[0].inset, checked[1]);

  // A rejected photo gets no copies.
  made.length = 0;
  const rejected = run({
    safeSearch: async () => ({...CLEAN, adult: "VERY_LIKELY"}),
    feedPhotos: (images) => {
      made.push(images);
      return fakeFeed(images);
    },
  });
  await rejectsWith(rejected.promise, "invalid-argument");
  assert.equal(made.length, 0);
});

test("a real photo gets its copies from sharp by default", async () => {
  // Required here, not at the top: the other tests never load sharp.
  const sharp = require("sharp");
  const real = (width, height) => sharp({create: {
    width, height, channels: 3, background: {r: 120, g: 60, b: 30},
  }}).jpeg({quality: 90}).toBuffer();
  const db = fakeDb({night: liveNight()});
  const bucket = fakeBucket();
  const post = await postNightPhoto({
    db, bucket, uid: "u", safeSearch: async () => CLEAN, now: NOW,
    data: {
      ...baseData(),
      mainJpegBase64: b64(await real(1440, 1920)),
      insetJpegBase64: b64(await real(810, 1080)),
    },
  });
  assert.deepEqual(bucket.calls.map((c) => c.name), POST_FILES);
  const sizes = await Promise.all(bucket.calls.slice(2).map(async (c) => {
    const meta = await sharp(c.buf).metadata();
    return [meta.width, meta.height];
  }));
  assert.deepEqual(sizes, [[810, 1080], [810, 1080]]);
  assert.ok(post.main_feed_url && post.inset_feed_url);
  const preview = await sharp(Buffer.from(post.preview, "base64")).metadata();
  assert.deepEqual([preview.width, preview.height], [24, 32]);
});

test("a post whose copies sharp can't make goes out without them",
    async () => {
      const errors = [];
      const logged = console.error;
      console.error = (...args) => errors.push(args);
      try {
        const {db, bucket, promise} = run({
          feedPhotos: async () => {
            throw new Error("Input buffer contains unsupported image format");
          },
        });
        const post = await promise;
        assert.deepEqual(bucket.calls.map((c) => c.name),
            [POST_FILES[0], POST_FILES[1]]);
        assert.ok(post.main_url && post.inset_url);
        assert.equal(post.main_feed_url, null);
        assert.equal(post.inset_feed_url, null);
        assert.equal(post.preview, null);
        const photoSet = db.calls.find((c) => c.path === PHOTO);
        for (const key of ["main_feed_url", "inset_feed_url", "preview"]) {
          assert.ok(!(key in photoSet.value), key);
        }
        assert.equal(db.data[COUNTER].count, 1);
        assert.equal(errors.length, 1, "logged");
      } finally {
        console.error = logged;
      }
    });

test("a feed copy that can't be stored is left out, not the post",
    async () => {
      const bucket = fakeBucket();
      const file = bucket.file;
      bucket.file = (name) => (name.endsWith("_inset_feed.jpg") ? {
        ...file(name),
        save: async () => {
          throw new Error("503 Service Unavailable");
        },
      } : file(name));
      const logged = console.error;
      console.error = () => {};
      try {
        const {db, promise} = run({bucket});
        const post = await promise;
        assert.ok(post.main_feed_url);
        assert.equal(post.inset_feed_url, null);
        assert.equal(post.preview, PREVIEW);
        const photoSet = db.calls.find((c) => c.path === PHOTO);
        assert.ok(!("inset_feed_url" in photoSet.value));
        assert.equal(photoSet.value.main_feed_url, post.main_feed_url);
      } finally {
        console.error = logged;
      }
    });

test("refuses, for now, a night that isn't shared (yet)", async () => {
  const later = {...liveNight(), started_at: S + HOUR};
  const cases = [
    {night: null},
    {night: later},
    // Not synced as ended yet, or made incognito, or deleted: an expired
    // copy left by TTL lag tells nothing more.
    {night: later, ended: {...liveNight(), ended_at: NOW - MIN,
      expires_at: Timestamp.fromMillis(NOW - 1)}},
  ];
  for (const opts of cases) {
    const {bucket, checked, promise} = run({db: fakeDb(opts)});
    await rejectsWith(
        promise, "failed-precondition", "Start a night to post.");
    assert.equal(checked.length, 0);
    assert.equal(bucket.calls.length, 0);
  }
});

test("an expired night is over", async () => {
  const {db, bucket, checked, promise} = run({
    db: fakeDb({
      night: {...liveNight(), expires_at: Timestamp.fromMillis(NOW - 1)},
    }),
  });
  await rejectsWith(promise, "out-of-range", "This night is over.");
  assert.equal(checked.length, 0);
  assert.equal(bucket.calls.length, 0);
  assert.equal(db.calls.length, 0);
});

test("an ended night still visible takes photos taken before it ended",
    async () => {
      const night = {...liveNight(), ended_at: NOW - 10 * MIN};
      const ok = run({
        db: fakeDb({night}),
        data: {takenAt: NOW - 11 * MIN},
      });
      assert.equal((await ok.promise).taken_at, NOW - 11 * MIN);
      // Up to a minute after the end.
      const edge = run({
        db: fakeDb({night}),
        data: {takenAt: NOW - 9 * MIN},
      });
      assert.equal((await edge.promise).taken_at, NOW - 9 * MIN);

      const late = run({
        db: fakeDb({night}),
        data: {takenAt: NOW - 8 * MIN},
      });
      await rejectsWith(late.promise, "out-of-range", "This night is over.");
      assert.equal(late.checked.length, 0);
      assert.equal(late.bucket.calls.length, 0);
      assert.equal(late.db.calls.length, 0);
    });

test("a live night takes photos up to 5 min ahead of server time", async () => {
  // A phone clock running fast is not a night that is over.
  const ahead = run({data: {takenAt: NOW + 3 * MIN}});
  assert.equal((await ahead.promise).taken_at, NOW + 3 * MIN);
  const edge = run({data: {takenAt: NOW + 5 * MIN}});
  assert.equal((await edge.promise).taken_at, NOW + 5 * MIN);
  const beyond = run({data: {takenAt: NOW + 5 * MIN + 1}});
  await rejectsWith(beyond.promise, "invalid-argument", "Invalid photo time.");
});

test("posts to the unexpired ended copy once the main doc moved on",
    async () => {
      const ended = {
        started_at: S, ended_at: NOW - 5 * MIN,
        expires_at: Timestamp.fromMillis(NOW + 2 * HOUR),
      };
      const {db, promise} = run({
        db: fakeDb({night: {...liveNight(), started_at: S + HOUR}, ended}),
        data: {takenAt: NOW - 6 * MIN},
      });
      const post = await promise;
      assert.equal(post.started_at, S);
      // The post outlives the copy it is shown with.
      assert.equal(db.data[PHOTO].expires_at.toMillis(),
          NOW + 2 * HOUR + 48 * HOUR);
      const late = run({
        db: fakeDb({night: {...liveNight(), started_at: S + HOUR}, ended}),
        data: {takenAt: NOW - 3 * MIN},
      });
      await rejectsWith(late.promise, "out-of-range", "This night is over.");
    });

test("a post racing account deletion or going incognito stores nothing",
    async () => {
      // Marked before the attempt is reserved: no SafeSearch call, and the
      // counter is not recreated.
      const early = run({db: fakeDb({night: liveNight(),
        inTx: {"account_deletions/u": {started_at: NOW}}})});
      await rejectsWith(early.promise, "permission-denied",
          "This account is being deleted.");
      assert.equal(early.checked.length, 0);
      assert.deepEqual(early.db.calls, []);
      // Marked, gone incognito or expired while SafeSearch runs: the final
      // transaction refuses, and only the attempt stays counted.
      for (const [path, value, code, message] of [
        ["account_deletions/u", {started_at: NOW}, "permission-denied",
          "This account is being deleted."],
        ["shared_nights/u", null, "failed-precondition",
          "Start a night to post."],
        ["shared_nights/u", {...liveNight(),
          expires_at: Timestamp.fromMillis(NOW - 1)}, "out-of-range",
        "This night is over."],
      ]) {
        const db = fakeDb({night: liveNight()});
        const {bucket, checked, promise} = run({
          db,
          safeSearch: async () => {
            db.data[path] = value;
            return CLEAN;
          },
        });
        await rejectsWith(promise, code, message);
        assert.equal(checked.length, 2);
        assert.equal(bucket.calls.length, 0);
        assert.deepEqual(db.calls.map((c) => c.path), RESERVED);
        assert.equal(db.data[COUNTER].attempts, 1);
        assert.equal(db.data[COUNTER].count, undefined);
      }
    });

test("a night gone incognito during the upload takes the post back",
    async () => {
      const db = fakeDb({night: liveNight()});
      const bucket = fakeBucket();
      const file = bucket.file;
      // The incognito trigger ran before the doc existed, so it left it.
      bucket.file = (name) => ({
        ...file(name),
        save: async (...args) => {
          db.data["shared_nights/u"] = null;
          return file(name).save(...args);
        },
      });
      const {promise} = run({db, bucket});
      // Retryable: the app drops it if the night is incognito on the phone.
      await rejectsWith(promise, "failed-precondition", "Start a night to post.");
      assert.equal(db.data[PHOTO], null);
      const ops = db.calls.map((c) => [c.op, c.path]);
      const set = ops.findIndex(([op, path]) => op === "set" && path === PHOTO);
      assert.ok(set >= 0);
      assert.deepEqual(ops.slice(set + 1), [
        ["delete", PHOTO],
        ["recursiveDelete", `night_threads/u_${S}_${PID}`],
      ]);
      assert.deepEqual(
          bucket.calls.filter((c) => c.op === "delete").map((c) => c.name),
          POST_FILES);
    });

test("a null ended_at still counts as live", async () => {
  const {promise} = run({
    db: fakeDb({night: {...liveNight(), ended_at: null}}),
  });
  assert.ok((await promise).id);
});

test("a rejected main or inset stores nothing but counts the attempt",
    async () => {
      for (const bad of [JPEG, INSET]) {
        const {db, bucket, promise} = run({
          safeSearch: async (buf) =>
            buf.equals(bad) ? {...CLEAN, adult: "VERY_LIKELY"} : CLEAN,
        });
        await rejectsWith(
            promise, "invalid-argument", "That photo can't be posted.");
        assert.equal(bucket.calls.length, 0);
        assert.deepEqual(db.calls.map((c) => c.path), RESERVED);
        assert.deepEqual(
            {...db.data[COUNTER], expires_at: undefined},
            {attempts: 1, expires_at: undefined});
        assert.deepEqual(userOf(db), FIRST_ATTEMPT);
      }
    });

test("a SafeSearch outage fails closed", async () => {
  const {bucket, promise} = run({
    safeSearch: async () => {
      throw new Error("down");
    },
  });
  await rejectsWith(promise, "unavailable");
  assert.equal(bucket.calls.length, 0);
});

// What the Vision client throws: a gRPC status, or a Node network error.
const transportError = (code) =>
  Object.assign(new Error(`vision ${code}`), {code});
// What index.js's safeSearch throws for an image Vision gave no verdict on.
const badImage = () =>
  Object.assign(new Error("no verdict"), {code: "bad-image"});

test("an image Vision gives no verdict on is final and keeps the attempt " +
    "and the gap", async () => {
  for (const safeSearch of [
    // A clean main and garbage after a JPEG header for the inset.
    async (buf) => {
      if (buf.equals(INSET)) throw badImage();
      return CLEAN;
    },
    async () => {
      throw badImage();
    },
  ]) {
    const db = fakeDb({night: liveNight()});
    const {bucket, promise} = run({db, safeSearch});
    await rejectsWith(
        promise, "invalid-argument", "That photo can't be posted.");
    assert.equal(bucket.calls.length, 0);
    assert.equal(db.data[COUNTER].attempts, 1);
    assert.equal(db.data[USER].window_attempts, 1);
    assert.equal(db.data[USER].last_at, NOW);
    // Sent again at once, it is slowed down, not checked again.
    const again = run({db, safeSearch, now: NOW + 1000});
    await rejectsWith(again.promise, "resource-exhausted",
        "Slow down a little.");
    assert.equal(again.checked.length, 0);
  }
});

test("a Vision outage gives the attempt back but keeps the gap", async () => {
  // Every image failed in the call itself: no verdict was billed.
  for (const code of [14, 4, 13, 8, "ECONNRESET", "ETIMEDOUT"]) {
    const db = fakeDb({night: liveNight(), counter: {count: 2, attempts: 7},
      user: {last_at: NOW - HOUR, window_start: NOW - HOUR,
        window_attempts: 9}});
    await rejectsWith(run({db, safeSearch: async () => {
      throw transportError(code);
    }}).promise, "unavailable", "Couldn't check that photo. Try again.");
    assert.equal(db.data[COUNTER].attempts, 7, String(code));
    assert.equal(db.data[USER].window_attempts, 9);
    // The 5 s spacing still applies.
    assert.equal(db.data[USER].last_at, NOW);
    await rejectsWith(run({db, now: NOW + 1000}).promise,
        "resource-exhausted", "Slow down a little.");
    await run({db, now: NOW + 5000}).promise;
    assert.equal(db.data[COUNTER].attempts, 8);
  }
  // One image got a verdict, or the failure isn't the transport's: the
  // attempt stays counted.
  for (const safeSearch of [
    async (buf) => {
      if (buf.equals(INSET)) throw transportError(14);
      return CLEAN;
    },
    async () => {
      throw new Error("down");
    },
    async () => {
      throw transportError(3);
    },
  ]) {
    const db = fakeDb({night: liveNight()});
    await rejectsWith(run({db, safeSearch}).promise, "unavailable");
    assert.equal(db.data[COUNTER].attempts, 1);
    assert.equal(db.data[USER].window_attempts, 1);
  }
  // A rejected verdict on one image is final, whatever the other did.
  const db = fakeDb({night: liveNight()});
  await rejectsWith(run({db, safeSearch: async (buf) => {
    if (buf.equals(INSET)) throw transportError(14);
    return {...CLEAN, adult: "VERY_LIKELY"};
  }}).promise, "invalid-argument", "That photo can't be posted.");
  assert.equal(db.data[COUNTER].attempts, 1);
});

test("validates sizes, numbers and times", async () => {
  const big = b64(Buffer.concat([
    Buffer.from([0xff, 0xd8, 0xff]),
    Buffer.alloc(1500001),
  ]));
  const cases = [
    [{mainJpegBase64: big}, "That photo is too large."],
    [{insetJpegBase64: b64(Buffer.concat([
      Buffer.from([0xff, 0xd8, 0xff]), Buffer.alloc(600 * 1024)]))},
    "That photo is too large."],
    [{drinkNumber: 1000}],
    [{drinkNumber: -1}],
    [{drinkNumber: 2.5}],
    [{bac: 0.7}],
    [{bac: -0.1}],
    [{drinkName: "x".repeat(61)}],
    [{drinkIcon: "x".repeat(41)}],
    [{takenAt: S - 60001}],
    [{takenAt: NOW + 5 * 60000 + 1}],
    [{takenAt: "now"}],
    [{startedAt: "x"}],
    [{startedAt: 0}],
    [{startedAt: -S}],
    [{startedAt: S + 0.5}],
    [{startedAt: 2 ** 53}],
    [{mainJpegBase64: b64(Buffer.from("not a jpeg at all"))},
      "That photo can't be posted."],
    [{insetJpegBase64: b64(Buffer.from("not a jpeg at all"))},
      "That photo can't be posted."],
  ];
  for (const [data, message] of cases) {
    const {bucket, promise} = run({data});
    await rejectsWith(promise, "invalid-argument", message);
    assert.equal(bucket.calls.length, 0);
  }
  const edge = run({data: {takenAt: S - 60000, bac: 0.6, drinkNumber: 0}});
  assert.ok((await edge.promise).id);
});

test("enforces 50 posts per night and 5 s between posts before SafeSearch",
    async () => {
      const full = run({
        db: fakeDb({night: liveNight(), counter: {count: 50, last_at: 0}}),
      });
      await rejectsWith(
          full.promise, "out-of-range", "That's the photo limit for this night.");
      assert.equal(full.checked.length, 0);
      assert.equal(full.bucket.calls.length, 0);
      assert.equal(full.db.calls.length, 0);

      const fast = run({
        db: fakeDb({
          night: liveNight(), counter: {count: 3}, user: {last_at: NOW - 4000},
        }),
      });
      await rejectsWith(fast.promise, "resource-exhausted", "Slow down a little.");
      assert.equal(fast.checked.length, 0);
      assert.equal(fast.bucket.calls.length, 0);
      assert.equal(fast.db.calls.length, 0);

      const ok = run({
        db: fakeDb({
          night: liveNight(), counter: {count: 49},
          user: {last_at: NOW - 5000},
        }),
      });
      await ok.promise;
      assert.equal(ok.db.data[COUNTER].count, 50);
    });

test("the transactions, not the plain reads, decide the limits", async () => {
  // The attempt is reserved in a transaction before SafeSearch.
  for (const [inTx, code, message] of [
    [{[COUNTER]: {count: 50}}, "out-of-range",
      "That's the photo limit for this night."],
    [{[COUNTER]: {count: 3, attempts: 100}}, "out-of-range",
      "That's the photo limit for this night."],
    [{[USER]: {last_at: NOW - 1000}}, "resource-exhausted",
      "Slow down a little."],
    [{[USER]: {window_start: NOW - HOUR, window_attempts: 200}},
      "out-of-range", "That's the photo limit for this night."],
  ]) {
    const {db, bucket, checked, promise} = run({
      db: fakeDb({night: liveNight(), inTx}),
    });
    await rejectsWith(promise, code, message);
    assert.equal(checked.length, 0);
    assert.equal(bucket.calls.length, 0);
    assert.equal(db.calls.length, 0);
  }
  // The last slot taken by another post while SafeSearch ran: the final
  // transaction refuses, with the attempt counted.
  const db = fakeDb({night: liveNight(), counter: {count: 49, last_at: 0}});
  const {bucket, checked, promise} = run({
    db,
    safeSearch: async () => {
      db.data[COUNTER] = {...db.data[COUNTER], count: 50};
      return CLEAN;
    },
  });
  await rejectsWith(
      promise, "out-of-range", "That's the photo limit for this night.");
  assert.equal(checked.length, 2);
  assert.equal(bucket.calls.length, 0);
  assert.equal(db.data[COUNTER].attempts, 1);
  assert.equal(db.data[PHOTO], null);
});

test("every SafeSearch attempt counts: past 100 a night is refused before it",
    async () => {
      const db = fakeDb({night: liveNight()});
      const racy = async () => ({...CLEAN, adult: "VERY_LIKELY"});
      const idOf = (i) => `P${String(i).padStart(19, "0")}`;
      for (let i = 0; i < 100; i++) {
        const {checked, promise} = run({
          db, safeSearch: racy, now: NOW + i * 5000, data: {photoId: idOf(i)},
        });
        await rejectsWith(
            promise, "invalid-argument", "That photo can't be posted.");
        assert.equal(checked.length, 2);
      }
      assert.equal(db.data[COUNTER].attempts, 100);
      assert.equal(db.data[COUNTER].count, undefined);
      for (const safeSearch of [racy, undefined]) {
        const last = run({
          db, safeSearch, now: NOW + 101 * 5000, data: {photoId: idOf(100)},
        });
        await rejectsWith(last.promise, "out-of-range",
            "That's the photo limit for this night.");
        assert.equal(last.checked.length, 0);
        assert.equal(last.bucket.calls.length, 0);
      }
      assert.equal(db.data[COUNTER].attempts, 100);
    });

test("parallel posts within 5 s: one reaches SafeSearch, the rest slow down",
    async () => {
      const db = fakeDb({night: liveNight()});
      const runs = Array.from({length: 5}, (_, i) => run({
        db, data: {photoId: `Q${String(i).padStart(19, "0")}`},
      }));
      const results = await Promise.allSettled(runs.map((r) => r.promise));
      const stored = results.filter((r) => r.status === "fulfilled");
      assert.equal(stored.length, 1);
      for (const r of results.filter((r) => r.status === "rejected")) {
        assert.equal(r.reason.code, "resource-exhausted");
        assert.equal(r.reason.message, "Slow down a little.");
      }
      assert.equal(runs.reduce((n, r) => n + r.checked.length, 0), 2);
      assert.equal(db.data[COUNTER].attempts, 1);
      assert.equal(db.data[COUNTER].count, 1);
    });

/**
 * Adds an unexpired ended copy, so night `started` takes photos taken
 * before NOW - 29 min.
 * @param {object} db a fakeDb
 * @param {number} started the night's started_at
 */
function addEndedNight(db, started) {
  db.data[`shared_nights/u/ended/${started}`] = {
    started_at: started, ended_at: NOW - 30 * MIN,
    expires_at: Timestamp.fromMillis(NOW + 2 * HOUR),
  };
}

test("parallel posts to two nights: one reaches SafeSearch", async () => {
  // The gap is the caller's, not the night's: nobody posts to two nights
  // within 5 s, and a new night must not reset it.
  const db = fakeDb({night: liveNight()});
  const S0 = NOW - 3 * HOUR;
  addEndedNight(db, S0);
  const runs = [
    run({db, data: {photoId: `A${"0".repeat(19)}`}}),
    run({db, data: {photoId: `B${"0".repeat(19)}`, startedAt: S0,
      takenAt: NOW - 40 * MIN}}),
  ];
  const results = await Promise.allSettled(runs.map((r) => r.promise));
  assert.deepEqual(results.map((r) => r.status).sort(),
      ["fulfilled", "rejected"]);
  const refused = results.find((r) => r.status === "rejected").reason;
  assert.equal(refused.code, "resource-exhausted");
  assert.equal(refused.message, "Slow down a little.");
  assert.equal(runs.reduce((n, r) => n + r.checked.length, 0), 2);
  assert.equal(db.data[USER].window_attempts, 1);
});

test("200 attempts in 24 h across nights: the 201st is refused before " +
    "SafeSearch", async () => {
  const db = fakeDb({night: liveNight()});
  const S0 = NOW - 3 * HOUR;
  const S1 = NOW - 6 * HOUR;
  addEndedNight(db, S0);
  addEndedNight(db, S1);
  const racy = async () => ({...CLEAN, adult: "VERY_LIKELY"});
  const post = (i, startedAt, safeSearch = racy) => run({
    db, safeSearch, now: NOW + i * 5000,
    data: {photoId: `P${String(i).padStart(19, "0")}`, startedAt,
      takenAt: NOW - 40 * MIN},
  });
  // Each night stays under its own cap of 100.
  for (let i = 0; i < 200; i++) {
    const {checked, promise} = post(i, i < 100 ? S : S0);
    await rejectsWith(
        promise, "invalid-argument", "That photo can't be posted.");
    assert.equal(checked.length, 2);
  }
  assert.equal(db.data[USER].window_attempts, 200);
  for (const safeSearch of [racy, async () => CLEAN]) {
    const last = post(200, S1, safeSearch);
    await rejectsWith(last.promise, "out-of-range",
        "That's the photo limit for this night.");
    assert.equal(last.checked.length, 0);
  }
  assert.equal(db.data[`night_photos/u/nights/${S1}`], undefined);

  // The window runs 24 h from its first attempt, then starts again.
  const full = {last_at: 0, window_attempts: 200};
  const inside = run({db: fakeDb({night: liveNight(),
    user: {...full, window_start: NOW - 24 * HOUR + 1}})});
  await rejectsWith(inside.promise, "out-of-range",
      "That's the photo limit for this night.");
  const after = fakeDb({night: liveNight(),
    user: {...full, window_start: NOW - 24 * HOUR}});
  await run({db: after}).promise;
  // A new window moves the doc's TTL along with it.
  assert.deepEqual(userOf(after), FIRST_ATTEMPT);
  // Within a window each attempt keeps it at window start + 48 h.
  await run({db: after, now: NOW + 10 * MIN,
    data: {photoId: `R${"0".repeat(19)}`}}).promise;
  assert.deepEqual(userOf(after), {...FIRST_ATTEMPT,
    last_at: NOW + 10 * MIN, window_attempts: 2});
});

test("needs a 20-character client photo id", async () => {
  for (const photoId of [
    undefined, null, 7, "", "short", PID + "x", PID.slice(1) + "_",
    PID.slice(1) + "/", "../" + PID.slice(3),
  ]) {
    const {bucket, checked, promise} = run({data: {photoId}});
    await rejectsWith(promise, "invalid-argument", "Invalid photo.");
    assert.equal(checked.length, 0);
    assert.equal(bucket.calls.length, 0);
  }
});

test("a repeated post returns the stored post with no check, slot or attempt",
    async () => {
      const db = fakeDb({night: liveNight()});
      const first = run({db});
      const post = await first.promise;
      const writes = db.calls.length;
      // Same request again, inside the 5 s gap: the stored post comes back.
      const again = run({db, now: NOW + 1000});
      assert.deepEqual(await again.promise, post);
      assert.equal(again.checked.length, 0);
      assert.equal(again.bucket.calls.length, 0);
      assert.equal(db.calls.length, writes);
      assert.equal(db.data[COUNTER].count, 1);
      assert.equal(db.data[COUNTER].attempts, 1);
      assert.deepEqual(userOf(db), FIRST_ATTEMPT);
      // At any limit too.
      db.data[COUNTER] = {...db.data[COUNTER], count: 50, attempts: 100};
      db.data[USER] = {...db.data[USER], window_attempts: 200};
      assert.deepEqual(await run({db, now: NOW + HOUR / 2}).promise, post);
      assert.equal(db.calls.length, writes);
    });

test("a post stored meanwhile is returned from the transaction without a slot",
    async () => {
      const stored = {
        taken_at: NOW - 2000, main_url: "m", inset_url: "i", drink_number: 2,
        drink_name: "Beer", expires_at: Timestamp.fromMillis(NOW + HOUR),
      };
      const {db, bucket, checked, promise} = run({
        db: fakeDb({
          night: liveNight(), counter: {count: 1, last_at: NOW - HOUR},
          inTx: {[PHOTO]: stored},
        }),
      });
      // A post from before the feed copies comes back with null for them.
      assert.deepEqual(await promise, {
        id: PID, started_at: S, taken_at: NOW - 2000, main_url: "m",
        main_feed_url: null, inset_url: "i", inset_feed_url: null,
        preview: null, drink_name: "Beer", drink_icon: null,
        drink_number: 2, bac: null,
      });
      assert.equal(checked.length, 2);
      assert.equal(bucket.calls.length, 0);
      // Only the attempt was reserved; no slot was taken.
      assert.deepEqual(db.calls.map((c) => c.path), RESERVED);
      assert.equal(db.data[COUNTER].count, 1);
      assert.equal(db.data[COUNTER].attempts, 1);
    });

test("checks both images at once and fails closed on either", async () => {
  let inFlight = 0;
  let most = 0;
  const {promise} = run({
    safeSearch: async () => {
      inFlight += 1;
      most = Math.max(most, inFlight);
      await new Promise((resolve) => setTimeout(resolve, 5));
      inFlight -= 1;
      return CLEAN;
    },
  });
  await promise;
  assert.equal(most, 2);

  for (const bad of [JPEG, INSET]) {
    const {bucket, db, promise} = run({
      safeSearch: async (buf) => {
        if (buf.equals(bad)) throw new Error("down");
        return CLEAN;
      },
    });
    await rejectsWith(promise, "unavailable");
    assert.equal(bucket.calls.length, 0);
    // The other image got its verdict (billed): nothing is given back.
    assert.deepEqual(db.calls.map((c) => c.path), RESERVED);
    assert.equal(db.data[COUNTER].attempts, 1);
  }
});

test("refuses a deleting account and a caller with no username, finally",
    async () => {
      // Both are final (the app stops retrying); only a night that isn't
      // synced yet stays failed-precondition.
      const a = run({db: fakeDb({night: liveNight(), deleting: true})});
      await rejectsWith(
          a.promise, "permission-denied", "This account is being deleted.");
      assert.equal(a.checked.length, 0);
      assert.equal(a.bucket.calls.length, 0);
      const b = run({db: fakeDb({night: liveNight(), profile: false})});
      await rejectsWith(
          b.promise, "permission-denied", "Pick a username first.");
      assert.equal(b.checked.length, 0);
      assert.equal(b.bucket.calls.length, 0);
    });

test("delete leaves a tombstone, then removes the doc, every file and the " +
    "photo thread, and is idempotent", async () => {
  const id = "AbCdEfGhIjKlMnOpQrSt";
  const db = fakeDb({night: liveNight()});
  const bucket = fakeBucket();
  for (let i = 0; i < 2; i++) {
    const result = await deleteNightPhoto({
      db, bucket, uid: "u", data: {startedAt: S, photoId: id}, now: NOW,
    });
    assert.deepEqual(result, {status: "deleted"});
  }
  assert.deepEqual(db.calls.slice(0, 3).map((c) => [c.op, c.path]), [
    ["set", `night_photos/u/nights/${S}/deleted/${id}`],
    ["delete", `night_photos/u/nights/${S}/photos/${id}`],
    ["recursiveDelete", `night_threads/u_${S}_${id}`],
  ]);
  // It lives as long as a post of that night could.
  const {value} = db.calls[0];
  assert.deepEqual(Object.keys(value).sort(), ["deleted_at", "expires_at"]);
  assert.equal(value.deleted_at, NOW);
  assert.equal(value.expires_at.toMillis(), NOW + HOUR + 48 * HOUR);
  // Both photos and their feed copies, each whether or not it exists.
  assert.deepEqual(bucket.calls.slice(0, 4).map((c) => c.name), POST_FILES);
  assert.ok(bucket.calls.every((c) => c.options.ignoreNotFound === true));
  assert.equal(db.calls.length, 6);

  // A night no longer visible: two days from now.
  const gone = fakeDb({night: null});
  await deleteNightPhoto({
    db: gone, bucket: fakeBucket(), uid: "u",
    data: {startedAt: S, photoId: id}, now: NOW,
  });
  assert.equal(gone.calls[0].value.expires_at.toMillis(), NOW + 48 * HOUR);
});

test("a deleted photo's post is refused before SafeSearch, retries too",
    async () => {
      for (const photo of [null, {taken_at: NOW, main_url: "m",
        drink_number: 1, expires_at: Timestamp.fromMillis(NOW + HOUR)}]) {
        const {db, bucket, checked, promise} = run({
          db: fakeDb({night: liveNight(), photo,
            tomb: {deleted_at: NOW - 1000}}),
        });
        await rejectsWith(promise, "out-of-range", "This photo was deleted.");
        assert.equal(checked.length, 0);
        assert.equal(bucket.calls.length, 0);
        assert.deepEqual(db.calls, []);
      }
    });

test("a delete landing while SafeSearch runs wins: nothing is stored",
    async () => {
      const db = fakeDb({night: liveNight()});
      const {bucket, checked, promise} = run({
        db,
        safeSearch: async () => {
          db.data[TOMB] = {deleted_at: NOW};
          return CLEAN;
        },
      });
      await rejectsWith(promise, "out-of-range", "This photo was deleted.");
      assert.equal(checked.length, 2);
      assert.equal(bucket.calls.length, 0);
      assert.equal(db.data[PHOTO], null);
      assert.equal(db.data[COUNTER].count, undefined);
    });

test("a delete landing during the upload wins: the post is taken back",
    async () => {
      const db = fakeDb({night: liveNight()});
      const bucket = fakeBucket();
      const file = bucket.file;
      // The delete finds no doc yet (the post hasn't written it); only its
      // tombstone tells the post.
      bucket.file = (name) => ({
        ...file(name),
        save: async (...args) => {
          db.data[TOMB] = {deleted_at: NOW};
          return file(name).save(...args);
        },
      });
      const {promise} = run({db, bucket});
      await rejectsWith(promise, "out-of-range", "This photo was deleted.");
      assert.equal(db.data[PHOTO], null);
      const ops = db.calls.map((c) => [c.op, c.path]);
      const set = ops.findIndex(([op, path]) => op === "set" && path === PHOTO);
      assert.ok(set >= 0);
      assert.deepEqual(ops.slice(set + 1), [
        ["delete", PHOTO],
        ["recursiveDelete", `night_threads/u_${S}_${PID}`],
      ]);
      assert.deepEqual(
          bucket.calls.filter((c) => c.op === "delete").map((c) => c.name),
          POST_FILES);
    });

test("delete is refused once the account is being deleted", async () => {
  const db = fakeDb({night: liveNight(), deleting: true});
  const bucket = fakeBucket();
  await rejectsWith(deleteNightPhoto({
    db, bucket, uid: "u", data: {startedAt: S, photoId: PID}, now: NOW,
  }), "permission-denied", "This account is being deleted.");
  assert.deepEqual(db.calls, []);
  assert.deepEqual(bucket.calls, []);
});

const THREAD = `u_${S}_${PID}`;
const ROWS = [
  {path: "activity/B/items/c_x", data: {thread: THREAD, at: NOW}},
  {path: "activity/C/items/r_x", data: {thread: `u_${S}_other`}},
];

test("deleting a post removes its activity rows before its thread",
    async () => {
      const db = fakeDb({night: liveNight(), rows: ROWS});
      await deleteNightPhoto({
        db, bucket: fakeBucket(), uid: "u", data: {startedAt: S, photoId: PID},
        now: NOW,
      });
      assert.deepEqual(db.groupQueries, [["items", "thread", "==", THREAD]]);
      assert.deepEqual(db.calls.slice(1).map((c) => [c.op, c.path]), [
        ["delete", PHOTO],
        ["delete", "activity/B/items/c_x"],
        ["recursiveDelete", `night_threads/${THREAD}`],
      ]);
    });

test("a failed activity row delete fails the post removal and keeps its " +
    "thread", async () => {
  const db = fakeDb({
    night: liveNight(), groupError: new Error("index missing"),
  });
  await assert.rejects(deleteNightPhoto({
    db, bucket: fakeBucket(), uid: "u", data: {startedAt: S, photoId: PID},
    now: NOW,
  }), /index missing/);
  assert.ok(!db.calls.some((c) => c.op === "recursiveDelete"));
});

test("delete rejects a bad photo id or start time", async () => {
  const db = fakeDb({night: liveNight()});
  for (const data of [
    {startedAt: S, photoId: "../x"},
    {startedAt: S, photoId: 5},
    {startedAt: "x", photoId: "AbCdEfGhIjKlMnOpQrSt"},
    {startedAt: 0, photoId: "AbCdEfGhIjKlMnOpQrSt"},
    {startedAt: -S, photoId: "AbCdEfGhIjKlMnOpQrSt"},
    {startedAt: S + 0.5, photoId: "AbCdEfGhIjKlMnOpQrSt"},
    {startedAt: 2 ** 53, photoId: "AbCdEfGhIjKlMnOpQrSt"},
  ]) {
    await assert.rejects(
        deleteNightPhoto({db, bucket: fakeBucket(), uid: "u", data}),
        (e) => e.code === "invalid-argument");
  }
});

/**
 * Fake Firestore for the cleanup paths.
 * @param {object} opts
 * @param {?object} opts.main shared_nights/u data, or null
 * @param {?object} opts.copy the ended copy's data for S, or null
 * @param {string[]} opts.threads night_threads doc ids matching the owner
 * and night, each with the given photo_id (null for the night's own thread)
 * @param {string[]} opts.photoDocs photo post ids that still exist
 * @param {Array} opts.reports [id, data] of the reports collection's docs
 * @param {Array} opts.rows activity rows `{path, data}` a group query finds
 * @return {object} a recording fake Firestore
 */
function cleanupDb({main = null, copy = null, threads = [], photoDocs = [],
  reports = [], rows = []}) {
  const calls = [];
  const queries = [];
  const groupQueries = [];
  const data = {
    "shared_nights/u": main,
    [`shared_nights/u/ended/${S}`]: copy,
  };
  for (const id of photoDocs) {
    data[`night_photos/u/nights/${S}/photos/${id}`] = {photo_id: id};
  }
  const ref = (path) => ({
    path,
    get: async () => ({
      exists: data[path] != null,
      data: () => data[path],
    }),
    set: async (value) => {
      calls.push({op: "set", path, value});
      data[path] = value;
    },
  });
  return {
    data,
    calls,
    queries,
    groupQueries,
    ...groupParts({rows, calls, groupQueries, groupError: null}),
    doc: ref,
    collection: (name) => {
      const filters = [];
      const query = {
        where: (field, op, value) => {
          filters.push([field, op, value]);
          return query;
        },
        get: async () => {
          queries.push({name, filters});
          if (name === "reports") {
            const matches = (doc) => filters.every(([field, op, value]) =>
              (op === "==" && doc[field] === value) ||
              (op === "<" && doc[field] < value));
            return {
              docs: reports.filter(([, doc]) => matches(doc))
                  .map(([id, doc]) => ({
                    ref: {
                      path: `reports/${id}`,
                      update: async (value) =>
                        calls.push({op: "update", path: `reports/${id}`, value}),
                    },
                    data: () => doc,
                  })),
            };
          }
          return {
            docs: threads.map(([id, photoId]) => ({
              id,
              ref: {path: `night_threads/${id}`},
              data: () => ({owner: "u", started_at: S, photo_id: photoId}),
            })),
          };
        },
      };
      return query;
    },
    recursiveDelete: async (r) =>
      calls.push({op: "recursiveDelete", path: r.path}),
  };
}

const withDeleteFiles = () => {
  const bucket = fakeBucket();
  bucket.deleteFiles = async (options) =>
    bucket.calls.push({op: "deleteFiles", ...options});
  return bucket;
};

const gone = {
  copy: {expires_at: Timestamp.fromMillis(NOW - HOUR)},
};

test("a deleted live night takes its photos, files and photo threads",
    async () => {
      const db = cleanupDb({
        threads: [
          ["u_" + S + "_AbCdEfGhIjKlMnOpQrSt", "AbCdEfGhIjKlMnOpQrSt"],
          ["u_" + S, undefined],
        ],
      });
      const bucket = withDeleteFiles();
      await deletePhotosOfDeletedNight({
        db, bucket, uid: "u", night: {started_at: S}, now: NOW,
      });
      assert.deepEqual(db.calls.map((c) => c.path), [
        `night_photos/u/nights/${S}`,
        `night_threads/u_${S}_AbCdEfGhIjKlMnOpQrSt`,
      ]);
      assert.deepEqual(bucket.calls, [
        {op: "deleteFiles", prefix: `night_photos/u/${S}/`, force: true},
      ]);
      assert.deepEqual(db.queries[0].filters, [
        ["owner", "==", "u"], ["started_at", "==", S],
      ]);
    });

test("a deleted night's photo threads take their activity rows",
    async () => {
      const db = cleanupDb({
        threads: [[THREAD, PID], [`u_${S}`, undefined]],
        rows: [
          ...ROWS,
          {path: "activity/D/items/n_x", data: {thread: `u_${S}`}},
        ],
      });
      await deletePhotosOfNight({
        db, bucket: withDeleteFiles(), uid: "u", startedAt: S,
      });
      assert.deepEqual(db.groupQueries, [["items", "thread", "==", THREAD]]);
      assert.deepEqual(db.calls.map((c) => [c.op, c.path]), [
        ["recursiveDelete", `night_photos/u/nights/${S}`],
        ["delete", "activity/B/items/c_x"],
        ["recursiveDelete", `night_threads/${THREAD}`],
      ]);
    });

test("a night that ran out keeps its activity rows, without the photo",
    async () => {
      for (const [expiresAt, op] of [[NOW - 1, "update"], [NOW + 1, "delete"]]) {
        const db = cleanupDb({threads: [[THREAD, PID]], rows: ROWS});
        await deletePhotosOfDeletedEndedCopy({
          db, bucket: withDeleteFiles(), uid: "u", started: String(S),
          night: {expires_at: Timestamp.fromMillis(expiresAt)}, now: NOW,
        });
        assert.deepEqual(db.calls.map((c) => [c.op, c.path]), [
          ["recursiveDelete", `night_photos/u/nights/${S}`],
          [op, "activity/B/items/c_x"],
          ["recursiveDelete", `night_threads/${THREAD}`],
        ]);
      }
    });

test("a deleted main doc keeps photos while the ended copy is alive",
    async () => {
      const db = cleanupDb({
        copy: {expires_at: Timestamp.fromMillis(NOW + HOUR)},
      });
      const bucket = withDeleteFiles();
      await deletePhotosOfDeletedNight({
        db, bucket, uid: "u", night: {started_at: S}, now: NOW,
      });
      assert.deepEqual(db.calls, []);
      assert.deepEqual(bucket.calls, []);
      // An expired copy, a missing one or a doc with no night do not keep it.
      for (const [copy, night, expected] of [
        [gone.copy, {started_at: S}, true],
        [null, {started_at: S}, true],
        [null, undefined, false],
      ]) {
        const d = cleanupDb({copy});
        await deletePhotosOfDeletedNight({
          db: d, bucket: withDeleteFiles(), uid: "u", night, now: NOW,
        });
        assert.equal(d.calls.length > 0, expected);
      }
    });

test("a deleted ended copy keeps photos while the main doc holds that night",
    async () => {
      const kept = cleanupDb({main: {started_at: S}});
      const keptBucket = withDeleteFiles();
      await deletePhotosOfDeletedEndedCopy({
        db: kept, bucket: keptBucket, uid: "u", started: String(S),
      });
      assert.deepEqual(kept.calls, []);
      assert.deepEqual(keptBucket.calls, []);

      for (const main of [null, {started_at: S + 1}]) {
        const db = cleanupDb({main});
        const bucket = withDeleteFiles();
        await deletePhotosOfDeletedEndedCopy({
          db, bucket, uid: "u", started: String(S),
        });
        assert.equal(db.calls[0].path, `night_photos/u/nights/${S}`);
        assert.equal(bucket.calls[0].prefix, `night_photos/u/${S}/`);
      }
      const bad = cleanupDb({});
      await deletePhotosOfDeletedEndedCopy({
        db: bad, bucket: withDeleteFiles(), uid: "u", started: "x",
      });
      assert.deepEqual(bad.calls, []);
    });

test("a retried cleanup keeps a night that came back", async () => {
  // Incognito on, a failed cleanup, incognito off, then the retry: the
  // main doc holds the night again, unexpired.
  const live = {started_at: S, expires_at: Timestamp.fromMillis(NOW + HOUR)};
  const back = cleanupDb({main: live});
  const backBucket = withDeleteFiles();
  await deletePhotosOfDeletedNight({
    db: back, bucket: backBucket, uid: "u", night: {started_at: S}, now: NOW,
  });
  assert.deepEqual(back.calls, []);
  assert.deepEqual(backBucket.calls, []);
  // Expired, or holding another night, it no longer keeps it.
  for (const main of [
    {...live, expires_at: Timestamp.fromMillis(NOW - 1)},
    {...live, started_at: S + 1},
  ]) {
    const db = cleanupDb({main});
    await deletePhotosOfDeletedNight({
      db, bucket: withDeleteFiles(), uid: "u", night: {started_at: S},
      now: NOW,
    });
    assert.equal(db.calls[0].path, `night_photos/u/nights/${S}`);
  }

  // A deleted ended copy that is back (written again), unexpired.
  const copy = {started_at: S, expires_at: Timestamp.fromMillis(NOW + HOUR)};
  const again = cleanupDb({copy});
  const againBucket = withDeleteFiles();
  await deletePhotosOfDeletedEndedCopy({
    db: again, bucket: againBucket, uid: "u", started: String(S), now: NOW,
  });
  assert.deepEqual(again.calls, []);
  assert.deepEqual(againBucket.calls, []);
  const expired = cleanupDb({
    copy: {...copy, expires_at: Timestamp.fromMillis(NOW - 1)},
  });
  await deletePhotosOfDeletedEndedCopy({
    db: expired, bucket: withDeleteFiles(), uid: "u", started: String(S),
    now: NOW,
  });
  assert.equal(expired.calls[0].path, `night_photos/u/nights/${S}`);
});

test("account deletion removes every photo of the account", async () => {
  const db = cleanupDb({});
  const bucket = withDeleteFiles();
  await deleteAllPhotos({db, bucket, uid: "u"});
  assert.deepEqual(db.calls, [
    {op: "recursiveDelete", path: "night_photos/u"},
  ]);
  assert.deepEqual(bucket.calls, [
    {op: "deleteFiles", prefix: "night_photos/u/", force: true},
  ]);
});

test("prefix deletes tolerate files another cleanup already deleted",
    async () => {
      // deleteFiles with force collects per-file errors and rejects with
      // the list once every file was tried.
      const failing = (errors) => {
        const bucket = withDeleteFiles();
        bucket.deleteFiles = async (options) => {
          bucket.calls.push({op: "deleteFiles", ...options});
          throw errors;
        };
        return bucket;
      };
      await deleteAllPhotos({
        db: cleanupDb({}), bucket: failing([{code: 404}, {code: 404}]),
        uid: "u",
      });
      // The night's photo threads still go.
      const db = cleanupDb({
        threads: [["u_" + S + "_" + PID, PID]],
      });
      await deletePhotosOfNight({
        db, bucket: failing([{code: 404}]), uid: "u", startedAt: S,
      });
      assert.deepEqual(db.calls.map((c) => c.path), [
        `night_photos/u/nights/${S}`, `night_threads/u_${S}_${PID}`,
      ]);

      for (const errors of [
        [{code: 500}], [{code: 404}, {code: 503}], {code: 403},
      ]) {
        await assert.rejects(deleteAllPhotos({
          db: cleanupDb({}), bucket: failing(errors), uid: "u",
        }), (e) => e === errors);
        await assert.rejects(deletePhotosOfNight({
          db: cleanupDb({}), bucket: failing(errors), uid: "u", startedAt: S,
        }), (e) => e === errors);
      }
    });

/**
 * A listed Storage file that records its own deletion.
 * @param {string} name
 * @param {number} age ms since it was created
 * @param {Function} [onDelete] runs when it is deleted
 * @return {object} the fake file
 */
function sweptFile(name, age, onDelete = () => {}) {
  const f = {
    name,
    metadata: {timeCreated: new Date(NOW - age).toISOString()},
    deleted: false,
  };
  f.delete = async () => {
    f.deleted = true;
    onDelete();
  };
  return f;
}

/**
 * A bucket listing each prefix in pages: pages[prefix] is a list of pages;
 * each but the last hands back the next page's token.
 * @param {object} pages prefix to arrays of files
 * @return {object} the fake bucket, with its listing calls
 */
function pagedBucket(pages) {
  const listed = [];
  return {
    listed,
    getFiles: async (options) => {
      listed.push(options);
      const list = pages[options.prefix] || [[]];
      const index = options.pageToken ? Number(options.pageToken.slice(1)) : 0;
      const next = index + 1 < list.length ?
        {...options, pageToken: `p${index + 1}`} : null;
      return [list[index], next, {}];
    },
  };
}

const liveMain = () => ({
  started_at: S, expires_at: Timestamp.fromMillis(NOW + HOUR),
});

test("sweep deletes orphaned files after a day and report copies after 30 days",
    async () => {
      const A = "AbCdEfGhIjKlMnOpQrSt";
      const B = "ZyXwVuTsRqPoNmLkJiHg";
      const C = "QqQqQqQqQqQqQqQqQqQq";
      const file = (name, age) => sweptFile(name, age);
      const DAY = 24 * HOUR;
      const files = {
        "night_photos/": [
          file(`night_photos/u/${S}/${A}_main.jpg`, 2 * DAY),
          file(`night_photos/u/${S}/${A}_inset.jpg`, 2 * DAY),
          file(`night_photos/u/${S}/${A}_main_feed.jpg`, 2 * DAY),
          file(`night_photos/u/${S}/${A}_inset_feed.jpg`, 2 * DAY),
          file(`night_photos/u/${S}/${B}_main.jpg`, 2 * DAY),
          file(`night_photos/u/${S}/${B}_inset.jpg`, 2 * DAY),
          file(`night_photos/u/${S}/${B}_main_feed.jpg`, 2 * DAY),
          file(`night_photos/u/${S}/${B}_inset_feed.jpg`, 2 * DAY),
          file(`night_photos/u/${S}/${C}_main.jpg`, HOUR),
          file(`night_photos/u/${S}/not-a-photo.txt`, 2 * DAY),
          file(`night_photos/u/${S}/${A}_big.jpg`, 2 * DAY),
          file(`night_photos/u/${S}/${A}_big_feed.jpg`, 2 * DAY),
        ],
        "reports/photos/": [
          file("reports/photos/old.jpg", 31 * DAY),
          file("reports/photos/new.jpg", 29 * DAY),
        ],
      };
      const bucket = pagedBucket({
        "night_photos/": [files["night_photos/"]],
        "reports/photos/": [files["reports/photos/"]],
      });
      // The night is still visible: only a missing post doc orphans a file.
      const db = cleanupDb({main: liveMain(), photoDocs: [A]});
      const lookups = [];
      const realDoc = db.doc;
      db.doc = (path) => {
        lookups.push(path);
        return realDoc(path);
      };
      await sweepNightPhotos({db, bucket, now: NOW});
      const deleted = (list) => list.filter((f) => f.deleted)
          .map((f) => f.name);
      // An orphan's feed copies go with it; a file the app never names is
      // left alone.
      assert.deepEqual(deleted(files["night_photos/"]), [
        `night_photos/u/${S}/${B}_main.jpg`,
        `night_photos/u/${S}/${B}_inset.jpg`,
        `night_photos/u/${S}/${B}_main_feed.jpg`,
        `night_photos/u/${S}/${B}_inset_feed.jpg`,
      ]);
      assert.deepEqual(deleted(files["reports/photos/"]),
          ["reports/photos/old.jpg"]);
      // One lookup per photo, however many files it has.
      assert.equal(lookups.filter((p) => p.endsWith(`/${A}`)).length, 1);
      // Listed a page at a time, never the whole bucket at once.
      for (const options of bucket.listed) {
        assert.equal(options.maxResults, 500);
        assert.equal(options.autoPaginate, false);
      }
    });

test("sweep deletes a night's files once the night is no longer visible",
    async () => {
      const A = "AbCdEfGhIjKlMnOpQrSt";
      const B = "ZyXwVuTsRqPoNmLkJiHg";
      const S2 = S + HOUR;
      // The main doc moved on to night S2 and S left no unexpired copy, so
      // S's files go even though their post doc is there and they are new.
      const files = [
        sweptFile(`night_photos/u/${S}/${A}_main.jpg`, HOUR),
        sweptFile(`night_photos/u/${S}/${A}_inset.jpg`, HOUR),
        sweptFile(`night_photos/u/${S}/${A}_main_feed.jpg`, HOUR),
        sweptFile(`night_photos/u/${S2}/${B}_main.jpg`, HOUR),
        sweptFile(`night_photos/u/${S2}/${B}_main_feed.jpg`, HOUR),
      ];
      const db = cleanupDb({
        main: {...liveMain(), started_at: S2},
        copy: {expires_at: Timestamp.fromMillis(NOW - 1)},
        photoDocs: [A],
      });
      const lookups = [];
      const realDoc = db.doc;
      db.doc = (path) => {
        lookups.push(path);
        return realDoc(path);
      };
      await sweepNightPhotos({
        db, bucket: pagedBucket({"night_photos/": [files]}), now: NOW,
      });
      assert.deepEqual(files.filter((f) => f.deleted).map((f) => f.name), [
        `night_photos/u/${S}/${A}_main.jpg`,
        `night_photos/u/${S}/${A}_inset.jpg`,
        `night_photos/u/${S}/${A}_main_feed.jpg`,
      ]);
      // One visibility lookup per night, however many files it has.
      assert.equal(
          lookups.filter((p) => p === `shared_nights/u/ended/${S}`).length, 1);
      assert.equal(lookups.filter((p) => p === "shared_nights/u").length, 2);
    });

test("sweep pages the listing and stops at its file or time budget",
    async () => {
      const night = (i) => sweptFile(
          `night_photos/u/${S}/P${String(i).padStart(19, "0")}_main.jpg`, HOUR);
      const pages = () => [[night(1), night(2)], [night(3), night(4)],
        [night(5)]];
      // No visible night: every file it reaches is deleted.
      const byCount = pages();
      const bucket = pagedBucket({"night_photos/": byCount});
      const db = cleanupDb({});
      await sweepNightPhotos({db, bucket, now: NOW, maxFiles: 3});
      assert.deepEqual(byCount.flat().map((f) => f.deleted),
          [true, true, true, false, false]);
      const nightCalls = bucket.listed
          .filter((o) => o.prefix === "night_photos/");
      assert.deepEqual(nightCalls.map((o) => o.pageToken), [undefined, "p1"]);
      // The next run starts at the first file this one didn't get to.
      assert.deepEqual(db.data["sweeps/night_photos"],
          {after: byCount[1][1].name});

      // 250 s per file against a 400 s budget: two files, then stop.
      let clock = 0;
      const byTime = pages().map((page) => page.map((f) => {
        const realDelete = f.delete;
        f.delete = async () => {
          clock += 250 * 1000;
          await realDelete();
        };
        return f;
      }));
      await sweepNightPhotos({
        db: cleanupDb({}), bucket: pagedBucket({"night_photos/": byTime}),
        now: NOW, clock: () => clock, maxMs: 400 * 1000,
      });
      assert.deepEqual(byTime.flat().map((f) => f.deleted),
          [true, true, false, false, false]);
    });

test("sweep counts only files that need a lookup or a delete", async () => {
  const S2 = S + HOUR;
  const name = (started, i) =>
    `night_photos/u/${started}/P${String(i).padStart(19, "0")}_main.jpg`;
  // Night S2 is visible, its files new: one lookup for the lot. Night S is
  // gone: a lookup and a delete each.
  const files = [
    sweptFile(name(S2, 1), HOUR), sweptFile(name(S2, 2), HOUR),
    sweptFile(name(S2, 3), HOUR), sweptFile(name(S, 4), HOUR),
    sweptFile(name(S, 5), HOUR),
  ];
  const db = cleanupDb({main: {...liveMain(), started_at: S2}});
  await sweepNightPhotos({
    db, bucket: pagedBucket({"night_photos/": [files]}), now: NOW, maxFiles: 2,
  });
  assert.deepEqual(files.map((f) => f.deleted),
      [false, false, false, true, false]);
  assert.deepEqual(db.data["sweeps/night_photos"], {after: name(S, 5)});
});

test("sweep resumes from its cursor and wraps around at the end", async () => {
  const order = [];
  const files = [1, 2, 3, 4, 5].map((i) => {
    const name = `night_photos/u/${S}/P${String(i).padStart(19, "0")}_main.jpg`;
    return sweptFile(name, HOUR, () => order.push(i));
  });
  // Lists what is left in [startOffset, endOffset), as Storage does.
  const listed = [];
  const bucket = {
    getFiles: async (options) => {
      listed.push(options);
      return [files.filter((f) => !f.deleted &&
        f.name.startsWith(options.prefix) &&
        (options.startOffset === undefined || f.name >= options.startOffset) &&
        (options.endOffset === undefined || f.name < options.endOffset)),
      null, {}];
    },
  };
  const ranges = () => listed.filter((o) => o.prefix === "night_photos/")
      .map((o) => [o.startOffset, o.endOffset]);
  const db = cleanupDb({});
  db.data["sweeps/night_photos"] = {after: files[2].name};

  // From the cursor to the end, then from the start up to the cursor.
  await sweepNightPhotos({db, bucket, now: NOW, maxFiles: 4});
  assert.deepEqual(order, [3, 4, 5, 1]);
  assert.deepEqual(ranges(), [
    [files[2].name, undefined], [undefined, files[2].name],
  ]);
  assert.deepEqual(db.data["sweeps/night_photos"], {after: files[1].name});

  // The next run finishes the round; with nothing left to resume, the one
  // after starts from the beginning.
  listed.length = 0;
  await sweepNightPhotos({db, bucket, now: NOW});
  assert.deepEqual(order, [3, 4, 5, 1, 2]);
  assert.deepEqual(db.data["sweeps/night_photos"], {after: null});
  listed.length = 0;
  await sweepNightPhotos({db, bucket, now: NOW});
  assert.deepEqual(ranges(), [[undefined, undefined]]);
});

test("a sweep that fails midway keeps its progress", async () => {
  let failing = true;
  const files = [1, 2, 3, 4, 5].map((i) => {
    const f = sweptFile(
        `night_photos/u/${S}/P${String(i).padStart(19, "0")}_main.jpg`, HOUR);
    const realDelete = f.delete;
    f.delete = async () => {
      if (i === 3 && failing) throw new Error("storage 503");
      await realDelete();
    };
    return f;
  });
  const bucket = {getFiles: async (options) => [files.filter((f) =>
    !f.deleted && f.name.startsWith(options.prefix) &&
    (options.startOffset === undefined || f.name >= options.startOffset)),
  null, {}]};
  const db = cleanupDb({});
  await assert.rejects(sweepNightPhotos({db, bucket, now: NOW}),
      /storage 503/);
  // The next run starts at the file it failed on.
  assert.deepEqual(db.data["sweeps/night_photos"], {after: files[2].name});
  assert.deepEqual(files.map((f) => f.deleted),
      [true, true, false, false, false]);
  failing = false;
  await sweepNightPhotos({db, bucket, now: NOW});
  assert.ok(files.every((f) => f.deleted));

  // A listing that fails before any file keeps the cursor it had.
  const broken = cleanupDb({});
  broken.data["sweeps/night_photos"] = {after: files[1].name};
  await assert.rejects(sweepNightPhotos({db: broken, now: NOW, bucket: {
    getFiles: async (options) => {
      if (options.prefix === "night_photos/") throw new Error("list failed");
      return [[], null, {}];
    },
  }}), /list failed/);
  assert.deepEqual(broken.data["sweeps/night_photos"],
      {after: files[1].name});
});

test("sweep drops a post report's copied fields with its 30-day-old files",
    async () => {
      const DAY = 24 * HOUR;
      const post = {photo_id: PID, main_copy: "reports/photos/old/main.jpg"};
      const db = cleanupDb({
        reports: [
          ["old", {kind: "post", created_at: NOW - 31 * DAY, post,
            post_copy_expires_at: NOW - DAY}],
          ["new", {kind: "post", created_at: NOW - 29 * DAY, post,
            post_copy_expires_at: NOW + DAY}],
          ["done", {kind: "post", created_at: NOW - 40 * DAY}],
          ["talk", {kind: "comment", created_at: NOW - 31 * DAY,
            comment: {text: "hi"}}],
        ],
      });
      const bucket = {getFiles: async () => [[]]};
      await sweepNightPhotos({db, bucket, now: NOW});
      // Only reports with copies due are read; a cleared one never again.
      assert.deepEqual(db.queries.map((q) => [q.name, q.filters]), [
        ["reports", [["post_copy_expires_at", "<", NOW]]],
      ]);
      const updates = db.calls.filter((c) => c.op === "update");
      assert.deepEqual(updates.map((c) => c.path), ["reports/old"]);
      const {value} = updates[0];
      assert.deepEqual(Object.keys(value).sort(),
          ["post", "post_copy_expires_at"]);
      for (const field of Object.values(value)) {
        assert.ok(field.isEqual(FieldValue.delete()));
      }
    });

// --- reporting a post ---------------------------------------------------

/**
 * @param {object} opts
 * @param {boolean} opts.friend the reporter "r" is a friend of owner "o"
 * @param {boolean} opts.post the post doc exists
 * @param {boolean} opts.inset the post has an inset
 * @param {boolean} opts.blocked the owner blocked the reporter
 * @return {object} a fake Firestore for reportedPost
 */
function reportDb({friend = true, post = true, inset = true,
  blocked = false} = {}) {
  const docs = {
    "shared_nights/o": liveNight(),
    "public_profiles/r": {username: "rita"},
    "public_profiles/o": {username: "olga"},
    [`night_photos/o/nights/${S}/photos/${PID}`]: post ? {
      taken_at: NOW - 5000, main_url: "m", drink_number: 2, bac: 0.05,
      drink_name: "Beer", ...(inset ? {inset_url: "i"} : {}),
    } : null,
    "friendships/o/friends/r": friend ? {} : null,
    "blocks/o/blocked/r": blocked ? {} : null,
  };
  let autoId = 0;
  const doc = (path) => ({
    path,
    id: path.split("/").pop(),
    get: async () => ({exists: docs[path] != null, data: () => docs[path]}),
    set: async (value) => {
      docs[path] = value;
    },
    create: async (value) => {
      // A report written meanwhile by the same call made twice at once.
      if (docs[path] != null) {
        throw Object.assign(new Error("already exists"), {code: 6});
      }
      docs[path] = value;
    },
  });
  return {
    docs,
    doc,
    collection: (name) => ({doc: () => doc(`${name}/auto${++autoId}`)}),
  };
}

const reportBucket = () => {
  const copies = [];
  const ops = [];
  return {
    copies,
    ops,
    file: (name) => ({
      name,
      copy: async (dest) => {
        copies.push([name, dest.name]);
        ops.push(["copy", dest.name]);
      },
      setMetadata: async (value) => ops.push(["setMetadata", name, value]),
    }),
  };
};
const NO_TOKEN = {metadata: {firebaseStorageDownloadTokens: null}};

const report = (db, bucket) => reportedPost({
  db, bucket, uid: "r", targetUid: "o", reportId: "rep1",
  data: {startedAt: S, photoId: PID},
});

test("reporting a post stores a copy of its files and fields", async () => {
  const bucket = reportBucket();
  const realNow = Date.now;
  Date.now = () => NOW;
  try {
    const result = await report(reportDb(), bucket);
    assert.deepEqual(bucket.copies, [
      [`night_photos/o/${S}/${PID}_main.jpg`, "reports/photos/rep1/main.jpg"],
      [`night_photos/o/${S}/${PID}_inset.jpg`, "reports/photos/rep1/inset.jpg"],
    ]);
    assert.deepEqual(result, {
      started_at: S, photo_id: PID, taken_at: NOW - 5000,
      drink_name: "Beer", drink_number: 2, bac: 0.05,
      main_copy: "reports/photos/rep1/main.jpg",
      inset_copy: "reports/photos/rep1/inset.jpg",
    });
    // Each copy loses the download token: only the developer reads it.
    assert.deepEqual(bucket.ops, [
      ["copy", "reports/photos/rep1/main.jpg"],
      ["setMetadata", "reports/photos/rep1/main.jpg", NO_TOKEN],
      ["copy", "reports/photos/rep1/inset.jpg"],
      ["setMetadata", "reports/photos/rep1/inset.jpg", NO_TOKEN],
    ]);
    const plain = reportBucket();
    const noInset = await report(reportDb({inset: false}), plain);
    assert.equal(noInset.inset_copy, null);
    assert.equal(plain.copies.length, 1);
    assert.deepEqual(plain.ops, [
      ["copy", "reports/photos/rep1/main.jpg"],
      ["setMetadata", "reports/photos/rep1/main.jpg", NO_TOKEN],
    ]);
  } finally {
    Date.now = realNow;
  }
});

test("a repeated post report copies and alerts once", async () => {
  const {reportUser} = require("./social");
  const realNow = Date.now;
  const realError = console.error;
  const logged = [];
  Date.now = () => NOW;
  console.error = (...args) => logged.push(args);
  try {
    const db = reportDb();
    const bucket = reportBucket();
    const data = {kind: "post", targetUid: "o", startedAt: S, photoId: PID};
    const id = `r_o_${S}_${PID}`;
    for (let i = 0; i < 2; i++) {
      assert.deepEqual(await reportUser({db, bucket, uid: "r", data}),
          {status: "reported"});
    }
    // Sent twice at once, it is stored and logged once too.
    const twice = reportDb();
    const results = await Promise.all([0, 1].map(() =>
      reportUser({db: twice, bucket: reportBucket(), uid: "r", data})));
    assert.deepEqual(results, [{status: "reported"}, {status: "reported"}]);

    assert.equal(db.docs[`reports/${id}`].post.main_copy,
        `reports/photos/${id}/main.jpg`);
    assert.equal(db.docs[`reports/${id}`].reporter, "r");
    // When the sweep deletes the copies and the copied fields.
    assert.equal(db.docs[`reports/${id}`].post_copy_expires_at,
        NOW + 30 * 24 * HOUR);
    assert.deepEqual(bucket.copies.map((c) => c[1]), [
      `reports/photos/${id}/main.jpg`, `reports/photos/${id}/inset.jpg`,
    ]);
    assert.equal(
        logged.filter(([tag]) => tag === "SOCIAL_REPORT").length, 2);
    // A bad photo is refused before any id is made of it.
    await assert.rejects(reportUser({db, bucket, uid: "r",
      data: {...data, photoId: "a/b"}}), (e) => e.code === "invalid-argument");
  } finally {
    Date.now = realNow;
    console.error = realError;
  }
});

test("a post report needs a visible photo the reporter may see", async () => {
  const realNow = Date.now;
  Date.now = () => NOW;
  try {
    const fails = async (db, code, message) => {
      const bucket = reportBucket();
      await assert.rejects(report(db, bucket), (e) =>
        e.code === code && (!message || e.message === message));
      assert.equal(bucket.copies.length, 0);
    };
    await fails(reportDb({post: false}), "not-found",
        "This photo is no longer available.");
    await fails(reportDb({friend: false}), "permission-denied");
    await fails(reportDb({blocked: true}), "permission-denied");
    for (const data of [
      {startedAt: S, photoId: "a/b"},
      {startedAt: 0, photoId: PID},
      {startedAt: -S, photoId: PID},
      {startedAt: S + 0.5, photoId: PID},
      {startedAt: 2 ** 53, photoId: PID},
    ]) {
      await assert.rejects(reportedPost({
        db: reportDb(), bucket: reportBucket(), uid: "r", targetUid: "o",
        reportId: "rep1", data,
      }), (e) => e.code === "invalid-argument");
    }
  } finally {
    Date.now = realNow;
  }
});

test("only {warm: true} is a warm-up, never a post", () => {
  assert.equal(isWarmUp({warm: true}), true);
  assert.equal(isWarmUp({warm: "true"}), false);
  assert.equal(isWarmUp({warm: false}), false);
  assert.equal(isWarmUp({photoId: PID, startedAt: S}), false);
  assert.equal(isWarmUp(null), false);
  assert.equal(isWarmUp(undefined), false);
  assert.equal(isWarmUp("warm"), false);
});

test("a warm-up reads the caller's profile, loads Vision and stores nothing",
    async () => {
      const read = [];
      let loaded = 0;
      const db = {
        doc: (path) => ({get: async () => {
          read.push(path);
          return {exists: true};
        }}),
      };
      const answer = await warmUp({
        db, uid: "u", warmSafeSearch: async () => {
          loaded += 1;
        },
      });
      assert.deepEqual(answer, {warm: true});
      assert.deepEqual(read, ["public_profiles/u"]);
      assert.equal(loaded, 1);
    });

test("a warm-up that can't finish still answers, so the post just runs cold",
    async () => {
      const db = {
        doc: () => ({get: async () => {
          throw new Error("unavailable");
        }}),
      };
      const answer = await warmUp({
        db, uid: "u", warmSafeSearch: () => {
          throw new Error("no vision");
        },
      });
      assert.deepEqual(answer, {warm: true});
    });

test("a warm-up's trace is a non-empty string, cut at its limit", () => {
  assert.equal(traceOf({warm: true, trace: "12:00:01.250 enqueue p1"}),
      "12:00:01.250 enqueue p1");
  assert.equal(traceOf({warm: true}), null);
  assert.equal(traceOf({warm: true, trace: ""}), null);
  assert.equal(traceOf({warm: true, trace: ["a"]}), null);
  assert.equal(traceOf({warm: true, trace: 7}), null);
  assert.equal(traceOf(null), null);
  const long = "x".repeat(MAX_TRACE_CHARS + 500);
  assert.equal(traceOf({warm: true, trace: long}).length, MAX_TRACE_CHARS);
});
