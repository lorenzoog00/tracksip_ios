// The words of a push. An app that registered "inbox" has every push's words in
// its own languages (Localizable.xcstrings, the keys starting with "push."),
// and iOS picks the phone's; an older app is sent the words in English.

/**
 * The aps.alert of a push.
 * @param {*} features what the phone's token registered
 * @param {string} key the text's key in the app, without "push."
 * @param {Array<string|number>} args what fills the text's gaps, in order
 * @param {string} english the words for an older app
 * @return {object} the alert
 */
function pushAlert(features, key, args, english) {
  if (!hasInbox(features)) return {body: english};
  return {"loc-key": `push.${key}`, "loc-args": args.map(String)};
}

/**
 * Whether the app keeps every push in its bell and has their words.
 * @param {*} features what the phone's token registered
 * @return {boolean}
 */
function hasInbox(features) {
  return Array.isArray(features) && features.includes("inbox");
}

module.exports = {pushAlert, hasInbox};
