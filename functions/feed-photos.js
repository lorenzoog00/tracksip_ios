// Light copies of a night photo for the feed. The feed draws every post on
// screen and the full view only the one opened, and with many friends out a
// feed of 1440 px originals took seconds to fill, black squares meanwhile.
// They are made here, from the very bytes SafeSearch passed, so friends never
// see a version of a photo other than the one that was checked.

// Long sides in px. 1080 fills the feed's full-width cell on a 3x phone. The
// inset gets the same: it is drawn small, but a tap in the feed swaps it into
// the full cell, where a smaller copy would show blurred.
const FEED_MAIN_MAX = 1080;
const FEED_INSET_MAX = 1080;
// The placeholder the app blurs and shows at once, before the photo loads:
// a few hundred bytes, so it rides in the post doc itself.
const PREVIEW_MAX = 32;
const FEED_QUALITY = 72;
const PREVIEW_QUALITY = 50;
// The app sends at most 1440 px. Anything far bigger is not one of its
// photos and would only cost memory, so sharp refuses it and the post goes
// out without copies.
const MAX_INPUT_PIXELS = 4096 * 4096;

let sharpModule = null;

/**
 * sharp, loaded on first use: index.js requires this file, and sharp's
 * native module would otherwise load on every function's cold start.
 * @return {Function} the sharp constructor
 */
function loadSharp() {
  if (!sharpModule) {
    sharpModule = require("sharp");
    // Each photo is processed once, so libvips' operation cache would only
    // hold memory on an instance that takes 16 posts at once.
    sharpModule.cache(false);
  }
  return sharpModule;
}

/**
 * One JPEG copy of an image, its long side at most maxSide (never enlarged).
 * Turned upright first: the copy carries no EXIF, so an orientation the
 * original states only in EXIF would otherwise be lost.
 * @param {Buffer} jpeg the image
 * @param {number} maxSide px
 * @param {object} options sharp's jpeg() options
 * @return {Promise<Buffer>}
 */
function shrink(jpeg, maxSide, options) {
  return loadSharp()(jpeg, {limitInputPixels: MAX_INPUT_PIXELS})
      .autoOrient()
      .resize({
        width: maxSide,
        height: maxSide,
        fit: "inside",
        withoutEnlargement: true,
      })
      .jpeg(options)
      .toBuffer();
}

/**
 * A post's feed copies: the main photo and the inset at feed size, and the
 * main photo's tiny preview as plain base64 (no data: prefix). Rejects when
 * sharp can't read either image; the post then goes out without copies.
 * @param {object} params
 * @param {Buffer} params.main the main photo, as SafeSearch passed it
 * @param {?Buffer} params.inset the inset, or null for none
 * @return {Promise<{mainFeed: Buffer, insetFeed: ?Buffer, preview: string}>}
 */
async function feedPhotos({main, inset}) {
  const feed = {quality: FEED_QUALITY, progressive: true};
  const [mainFeed, insetFeed, preview] = await Promise.all([
    shrink(main, FEED_MAIN_MAX, feed),
    inset ? shrink(inset, FEED_INSET_MAX, feed) : null,
    shrink(main, PREVIEW_MAX, {quality: PREVIEW_QUALITY}),
  ]);
  return {mainFeed, insetFeed, preview: preview.toString("base64")};
}

module.exports = {FEED_MAIN_MAX, FEED_INSET_MAX, PREVIEW_MAX, feedPhotos};
