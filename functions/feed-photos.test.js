const {test} = require("node:test");
const assert = require("node:assert/strict");
const sharp = require("sharp");
const {
  FEED_MAIN_MAX, FEED_INSET_MAX, PREVIEW_MAX, feedPhotos,
} = require("./feed-photos");

/**
 * A JPEG of the given size, a little noisy so it compresses like a photo.
 * @param {number} width
 * @param {number} height
 * @param {number} [orientation] an EXIF orientation to state
 * @return {Promise<Buffer>}
 */
async function photo(width, height, orientation) {
  const pixels = Buffer.alloc(width * height * 3);
  for (let i = 0; i < pixels.length; i++) {
    pixels[i] = (i * 7 + (i % 13) * 31) & 0xff;
  }
  let image = sharp(pixels, {raw: {width, height, channels: 3}});
  if (orientation) image = image.withMetadata({orientation});
  return image.jpeg({quality: 90}).toBuffer();
}

const isJpeg = (buffer) =>
  buffer[0] === 0xff && buffer[1] === 0xd8 && buffer[2] === 0xff;

test("the feed copies are the app's photos at feed size, and the preview " +
    "is tiny plain base64", async () => {
  assert.deepEqual([FEED_MAIN_MAX, FEED_INSET_MAX, PREVIEW_MAX],
      [1080, 1080, 32]);
  // What the app sends: a 1440 px main photo and an inset of 1080.
  const main = await photo(1440, 1920);
  const inset = await photo(810, 1080);
  const copies = await feedPhotos({main, inset});

  assert.ok(isJpeg(copies.mainFeed));
  const mainMeta = await sharp(copies.mainFeed).metadata();
  assert.deepEqual([mainMeta.width, mainMeta.height], [810, 1080]);
  assert.equal(mainMeta.isProgressive, true);
  assert.ok(copies.mainFeed.length < main.length / 2,
      `${copies.mainFeed.length} vs ${main.length}`);

  assert.ok(isJpeg(copies.insetFeed));
  const insetMeta = await sharp(copies.insetFeed).metadata();
  assert.deepEqual([insetMeta.width, insetMeta.height], [810, 1080]);
  assert.equal(insetMeta.isProgressive, true);

  assert.equal(typeof copies.preview, "string");
  assert.match(copies.preview, /^[A-Za-z0-9+/]+=*$/, "no data: prefix");
  const preview = Buffer.from(copies.preview, "base64");
  assert.ok(isJpeg(preview));
  const previewMeta = await sharp(preview).metadata();
  assert.deepEqual([previewMeta.width, previewMeta.height], [24, 32]);
  // Small enough to ride in the post doc.
  assert.ok(copies.preview.length < 2000, String(copies.preview.length));
});

test("a photo already small is never enlarged", async () => {
  const copies = await feedPhotos({
    main: await photo(200, 100), inset: await photo(90, 120),
  });
  const main = await sharp(copies.mainFeed).metadata();
  assert.deepEqual([main.width, main.height], [200, 100]);
  const inset = await sharp(copies.insetFeed).metadata();
  assert.deepEqual([inset.width, inset.height], [90, 120]);
  const preview = await sharp(Buffer.from(copies.preview, "base64"))
      .metadata();
  assert.deepEqual([preview.width, preview.height], [32, 16]);
});

test("a post without an inset gets no inset copy", async () => {
  const copies = await feedPhotos({main: await photo(400, 300), inset: null});
  assert.equal(copies.insetFeed, null);
  assert.ok(isJpeg(copies.mainFeed));
  assert.ok(copies.preview.length > 0);
});

test("a photo turned only in its EXIF comes out upright", async () => {
  // Stored 300 x 200, EXIF says turn it a quarter: it shows 200 x 300.
  const copies = await feedPhotos({
    main: await photo(300, 200, 6), inset: null,
  });
  const main = await sharp(copies.mainFeed).metadata();
  assert.deepEqual([main.width, main.height], [200, 300]);
  assert.ok(!main.orientation || main.orientation === 1);
  const preview = await sharp(Buffer.from(copies.preview, "base64"))
      .metadata();
  assert.equal(preview.height, 32);
  assert.ok(preview.width < 32, String(preview.width));
});

test("bytes sharp can't read reject, so the post goes out without copies",
    async () => {
      const garbage = Buffer.concat([
        Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(64, 7),
      ]);
      await assert.rejects(feedPhotos({main: garbage, inset: null}));
      await assert.rejects(feedPhotos({
        main: await photo(100, 100), inset: garbage,
      }));
    });
