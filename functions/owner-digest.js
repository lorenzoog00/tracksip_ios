const {createHash, timingSafeEqual} = require("node:crypto");
const {maxSpendMxn, usageMonth} = require("./report-policy");

const HOUR_MS = 60 * 60 * 1000;
const DAY_MS = 24 * HOUR_MS;
// The owner's day. Mexico City has been UTC-6 all year since it dropped
// daylight saving time in 2022.
const OWNER_UTC_OFFSET_MS = -6 * HOUR_MS;
const USERS_PER_PAGE = 1000; // the most listUsers returns at once

/**
 * Whether a request carries the digest token. The server that asks keeps the
 * token; this side only knows its SHA-256, which is safe in a public repo
 * because the token is 32 random bytes and cannot be guessed from it.
 * @param {string|undefined} header the Authorization header
 * @param {string} sha256 the token's SHA-256 in hex; anything else, an empty
 *     value included, lets nobody in
 * @return {boolean}
 */
function isDigestToken(header, sha256) {
  if (!/^[0-9a-f]{64}$/.test(sha256 || "")) return false;
  const [, token] = /^Bearer (\S+)$/.exec(header || "") || [];
  if (!token) return false;
  return timingSafeEqual(
      createHash("sha256").update(token).digest(),
      Buffer.from(sha256, "hex"),
  );
}

/**
 * The owner's last whole day, and the month it belongs to, as instants.
 * @param {number} now milliseconds
 * @return {{day: string, from: number, to: number, monthFrom: number}} `to`
 *     is excluded
 */
function lastWholeDay(now) {
  const local = now + OWNER_UTC_OFFSET_MS;
  const today = Math.floor(local / DAY_MS) * DAY_MS;
  const day = new Date(today - DAY_MS).toISOString().slice(0, 10);
  return {
    day,
    from: today - DAY_MS - OWNER_UTC_OFFSET_MS,
    to: today - OWNER_UTC_OFFSET_MS,
    monthFrom: Date.parse(`${day.slice(0, 7)}-01T00:00:00Z`) -
      OWNER_UTC_OFFSET_MS,
  };
}

/**
 * Counts accounts by when they were made and last seen. "Seen" is the last
 * time the app renewed its sign-in, which it does within an hour of being used.
 * @param {object} args
 * @param {object} args.auth Firebase Auth
 * @param {number} args.now milliseconds
 * @param {object} args.period what lastWholeDay returned
 * @return {Promise<object>} counts only
 */
async function countUsers({auth, now, period}) {
  const counts = {
    total: 0, newYesterday: 0, newLast7Days: 0, newThisMonth: 0,
    activeLast7Days: 0,
  };
  let pageToken;
  do {
    const page = await auth.listUsers(USERS_PER_PAGE, pageToken);
    for (const {metadata} of page.users) {
      const created = Date.parse(metadata.creationTime);
      const seen = Date.parse(
          metadata.lastRefreshTime || metadata.lastSignInTime);
      counts.total++;
      if (seen >= now - 7 * DAY_MS) counts.activeLast7Days++;
      if (created >= period.to) continue; // today, which is not over
      if (created >= period.from) counts.newYesterday++;
      if (created >= period.to - 7 * DAY_MS) counts.newLast7Days++;
      if (created >= period.monthFrom) counts.newThisMonth++;
    }
    pageToken = page.pageToken;
  } while (pageToken);
  return counts;
}

/**
 * Calls to Claude in the spend ledger's current month, and an estimate of their
 * cost: each at the worst case the budget prices. Not a ceiling, since emoji
 * cost more tokens than priced and a retried request is counted once.
 * @param {object} args
 * @param {object} args.db Firestore
 * @param {number} args.now milliseconds
 * @return {Promise<{month: string, calls: number, estimatedCostMxn: number}>}
 */
async function countAiCalls({db, now}) {
  const month = usageMonth(now);
  const ledgers = await db.collectionGroup("report_usage")
      .where("month", "==", month).select("total").get();
  const calls = ledgers.docs
      .reduce((sum, doc) => sum + (doc.data().total || 0), 0);
  return {
    month,
    calls,
    estimatedCostMxn: Math.round(maxSpendMxn(calls) * 100) / 100,
  };
}

/**
 * How many documents a query matches, without reading them.
 * @param {object} query
 * @return {Promise<number>}
 */
async function count(query) {
  return (await query.count().get()).data().count;
}

/**
 * Counts nights by when they started, up to the end of the owner's day. Uses
 * the collection-group index on started_at that endIdleNights already has.
 * @param {object} args
 * @param {object} args.db Firestore
 * @param {object} args.period what lastWholeDay returned
 * @return {Promise<object>} counts only
 */
async function countNights({db, period}) {
  const nights = db.collectionGroup("night_events")
      .where("started_at", "<", period.to);
  const since = (from) => count(nights.where("started_at", ">=", from));
  const [total, yesterday, last7Days, thisMonth] = await Promise.all([
    count(nights),
    since(period.from),
    since(period.to - 7 * DAY_MS),
    since(period.monthFrom),
  ]);
  return {total, yesterday, last7Days, thisMonth};
}

/**
 * The owner's daily numbers. Totals only: the server that reads this is not
 * trusted with anything about a person, so no uid, name, date or text of
 * anyone's may be added here.
 * @param {object} args
 * @param {object} args.db Firestore
 * @param {object} args.auth Firebase Auth
 * @param {number} [args.now] milliseconds
 * @return {Promise<object>}
 */
async function ownerDigest({db, auth, now = Date.now()}) {
  const period = lastWholeDay(now);
  const reports = db.collection("reports");
  const [users, nights, ai, reportsTotal, reportsYesterday, photosPending] =
    await Promise.all([
      countUsers({auth, now, period}),
      countNights({db, period}),
      countAiCalls({db, now}),
      count(reports),
      count(reports.where("created_at", ">=", period.from)
          .where("created_at", "<", period.to)),
      count(db.collection("recovery_library")
          .where("review", "==", "pending")),
    ]);
  return {
    day: period.day,
    users,
    nights,
    ai,
    reports: {total: reportsTotal, yesterday: reportsYesterday},
    photosPending,
  };
}

module.exports = {isDigestToken, lastWholeDay, ownerDigest};
