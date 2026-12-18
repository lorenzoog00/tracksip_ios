/**
 * What the app asks for at launch because it cannot ship inside the build.
 *
 * The repo is public, so the TikTok App Secret is not in Info.plist. The app
 * needs it before anyone signs in (an install is reported on first launch),
 * so the callable asks for no account: App Check is what limits it to real
 * installs of the app.
 *
 * A value that is not set comes back as an empty string, which the app reads
 * as "leave TikTok off". It must never be an error: attribution is not worth
 * a failed launch step.
 * @param {{tiktokAppSecret: string}} values
 * @return {{tiktokAppSecret: string}}
 */
function clientConfig({tiktokAppSecret} = {}) {
  const secret = typeof tiktokAppSecret === "string" ?
    tiktokAppSecret.trim() : "";
  return {tiktokAppSecret: secret};
}

module.exports = {clientConfig};
