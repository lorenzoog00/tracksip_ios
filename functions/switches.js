/**
 * What the owner can turn off from the Firebase console, with no deploy and no
 * new build: the fields of the Firestore document server_config/switches
 * (docs/remote-switches.md). The check runs here, on the server, so it holds
 * for every version of the app already installed.
 *
 * A callable is off only while its field is exactly the boolean `false`. No
 * document, no field and any other value leave it on: a typo in the console
 * must never take the app down. A read that fails keeps the last copy, and an
 * instance that has no copy yet runs everything.
 */
const {HttpsError} = require("firebase-functions/v2/https");
// Not `console`: its lines reach Cloud Logging without the severity the
// owner's alert on errors goes by.
const logger = require("firebase-functions/logger");

/**
 * Where the switches live. No rule in firestore.rules matches it, so no app
 * can read or write it: only the console and this server.
 */
const SWITCHES_PATH = "server_config/switches";

/**
 * Callable name → the field that turns it off. What people protect themselves
 * with is never listed: blocking, reporting, and deleting a photo, a comment
 * or the account always answer (switches.test.js holds the whole list).
 */
const SWITCH_OF = {
  requestReport: "ai_reports",
  lookupDrink: "drink_lookup",
  postNightPhoto: "photo_posting",
  addComment: "comments_and_reactions",
  reactToNight: "comments_and_reactions",
  matchContacts: "contact_matching",
  searchUsers: "user_search",
  sendFriendRequest: "friend_requests",
  setAvatar: "avatar_upload",
};

/** Every field, once. */
const FIELDS = [...new Set(Object.values(SWITCH_OF))];

/**
 * What a paused callable still does, by its request data, each with its
 * handler's own test. Taking a reaction back or removing a profile photo is
 * removing what one shared, and that always answers.
 */
const STILL_ANSWERS = {
  reactToNight: (data) => !data || data.emoji == null,
  setAvatar: (data) => !!data && data.jpegBase64 === null,
};

/** How long one instance trusts its copy: a change is live within this. */
const REFRESH_MS = 30000;

/**
 * How long the document is waited for, in milliseconds. A call waits `later`
 * and then goes on with the copy its instance has, or `first` while the
 * instance has none: with no copy, a paused callable would run. A read that
 * takes longer than `limit` is given up, so that the next interval asks again.
 */
const WAITS = {first: 5000, later: 2000, limit: 10000};

/**
 * What the app shows as it stands, so it is a whole sentence, in Spanish when
 * Spanish is the phone's first language.
 */
const PAUSED = {
  en: "This is paused for a moment. Please try again later.",
  es: "Esto está en pausa por un momento. Intenta de nuevo más tarde.",
};

/**
 * The pause sentence in the caller's first language, English unless that is
 * Spanish.
 * @param {Object} request The callable's request.
 * @return {string}
 */
function pausedMessage(request) {
  const header = request && request.rawRequest && request.rawRequest.headers ?
    request.rawRequest.headers["accept-language"] : "";
  return /^\s*es\b/i.test(String(header || "")) ? PAUSED.es : PAUSED.en;
}

/**
 * The document's fields. The ones it lacks are written as `true` first, so
 * that turning something off in the console is changing a value that is
 * already there, with no name to type. A value someone set is never touched.
 * @param {Object} db The Admin SDK's Firestore.
 * @param {Object} log Has `warn`, for tests.
 * @return {Promise<Object>}
 */
async function readSwitches(db, log = logger) {
  const ref = db.doc(SWITCHES_PATH);
  const lacking = (fields) => FIELDS.filter((field) => !(field in fields));
  const fields = (await ref.get()).data() || {};
  if (lacking(fields).length === 0) return fields;
  try {
    // In a transaction: the owner may be turning one off at this moment.
    return await db.runTransaction(async (tx) => {
      const current = (await tx.get(ref)).data() || {};
      const added = Object.fromEntries(
          lacking(current).map((field) => [field, true]));
      if (Object.keys(added).length > 0) tx.set(ref, added, {merge: true});
      return {...current, ...added};
    });
  } catch (error) {
    log.warn(`${SWITCHES_PATH} could not be filled in`, error);
    return fields;
  }
}

/**
 * The switches as one instance sees them.
 *
 * A paused callable answers `aborted`, a code the app has no special case
 * for: a photo waits in its queue and posts once the switch is back on, and
 * the other screens show a failure that can be tried again. It is not
 * `unavailable`, the HTTP 503 that would count as a backend error in the
 * owner's alert for the whole of a pause they chose.
 * @param {Object} deps `read` resolves to the document's fields, or to
 *   nothing when it does not exist. For tests: `now` is the clock in
 *   milliseconds, `log` has `error` and `warn`, and `waits` is WAITS.
 * @return {Object} `isOff(callable)`, and `pausable(callable, handler)`: the
 *   handler that refuses while its switch is off.
 */
function makeSwitches({read, now = Date.now, log = logger, waits = WAITS}) {
  let fields = {};
  let loaded = false;
  let readAt = -Infinity;
  let reading = null;
  let gaveUpOn = null;
  let said = "";

  // What is off, and what the document holds that turns nothing off, said
  // each time it changes: the trace that a switch took effect, or that a
  // field was mistyped. A warning, so the owner's alert on errors stays quiet.
  const say = () => {
    const off = FIELDS.filter((field) => fields[field] === false);
    const ignored = Object.keys(fields).filter((field) =>
      !FIELDS.includes(field) || typeof fields[field] !== "boolean");
    const line =
        `switches: off = [${off.join(", ")}], ignored = [${ignored.join(", ")}]`;
    const nothing = off.length + ignored.length === 0;
    if (line !== said && !(said === "" && nothing)) log.warn(line);
    said = line;
  };

  // A read that fails, or that outlives `waits.limit`, keeps the last copy
  // and waits out the interval like a good one: a Firestore hiccup must not
  // add a failed read to every call. The copy is as old as its request, not
  // as its answer.
  const refresh = async () => {
    const askedAt = now();
    let timer;
    const overdue = new Promise((_, reject) => {
      timer = setTimeout(reject, waits.limit, new Error("timed out"));
    });
    try {
      fields = (await Promise.race([read(), overdue])) || {};
      loaded = true;
      say();
    } catch (error) {
      log.error(`${SWITCHES_PATH} unreadable; keeping the last copy`, error);
    } finally {
      clearTimeout(timer);
    }
    readAt = askedAt;
  };

  // One read for all the calls that arrive while it is out, and none of them
  // waits for it for long: a slow Firestore must not hold every call. Past
  // the wait they go on with the last copy for an interval, and the read
  // still counts when it lands.
  const fresh = async () => {
    reading = reading || refresh().finally(() => {
      reading = null;
    });
    const asked = reading;
    const patience = loaded ? waits.later : waits.first;
    let timer;
    const late = new Promise((resolve) => {
      timer = setTimeout(resolve, patience, true);
    });
    if (await Promise.race([asked, late])) {
      readAt = now();
      if (gaveUpOn !== asked) {
        gaveUpOn = asked;
        log.warn(`switches: no answer in ${patience} ms; ` + (loaded ?
          "going on with the last copy" :
          "this instance has no copy yet, so nothing is paused on it"));
      }
    }
    clearTimeout(timer);
  };

  const isOff = async (callable) => {
    if (!Object.hasOwn(SWITCH_OF, callable)) return false;
    if (now() - readAt >= REFRESH_MS) await fresh();
    return fields[SWITCH_OF[callable]] === false;
  };

  // A callable with no switch gets its own handler back, untouched.
  const pausable = (callable, handler) => {
    if (!Object.hasOwn(SWITCH_OF, callable)) return handler;
    const stillAnswers = Object.hasOwn(STILL_ANSWERS, callable) ?
      STILL_ANSWERS[callable] : () => false;
    return async (request, ...rest) => {
      const data = request ? request.data : undefined;
      if (!stillAnswers(data) && await isOff(callable)) {
        throw new HttpsError("aborted", pausedMessage(request));
      }
      return handler(request, ...rest);
    };
  };

  return {isOff, pausable};
}

module.exports = {
  makeSwitches, readSwitches, pausedMessage,
  SWITCH_OF, SWITCHES_PATH, REFRESH_MS, PAUSED,
};
