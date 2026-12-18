const {test} = require("node:test");
const assert = require("node:assert/strict");
const {clientConfig} = require("./client-config");

test("hands back the TikTok App Secret", () => {
  assert.deepEqual(
      clientConfig({tiktokAppSecret: "abc123"}),
      {tiktokAppSecret: "abc123"},
  );
});

// Secret Manager values often carry the newline of the file they came from,
// and TikTok rejects a secret with one.
test("trims whitespace around the secret", () => {
  assert.deepEqual(
      clientConfig({tiktokAppSecret: " abc123\n"}),
      {tiktokAppSecret: "abc123"},
  );
});

test("an unset secret is an empty string, never an error", () => {
  assert.deepEqual(clientConfig({}), {tiktokAppSecret: ""});
  assert.deepEqual(clientConfig(), {tiktokAppSecret: ""});
  assert.deepEqual(
      clientConfig({tiktokAppSecret: undefined}),
      {tiktokAppSecret: ""},
  );
});

// The app calls this before sign-in, so App Check is the only gate. Without
// it anyone holding the public Firebase config could read the secret.
test("getClientConfig turns away a request with no App Check token", async () => {
  process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || "demo-config";
  const {getClientConfig} = require("./index.js");
  assert.deepEqual(
      getClientConfig.__endpoint.secretEnvironmentVariables.map((s) => s.key),
      ["TIKTOK_APP_SECRET"],
  );

  const headers = {"content-type": "application/json"};
  const request = {
    method: "POST",
    headers,
    body: {data: {}},
    rawBody: Buffer.from("{}"),
    header: (name) => headers[name.toLowerCase()],
    get: (name) => headers[name.toLowerCase()],
    on() {},
  };
  const answer = await new Promise((resolve) => {
    const response = {
      statusCode: 200,
      status(code) {
        this.statusCode = code;
        return this;
      },
      setHeader() {},
      getHeader() {},
      set() {
        return this;
      },
      on() {},
      send(body) {
        resolve({status: this.statusCode, body});
      },
    };
    getClientConfig(request, response);
  });

  assert.equal(answer.status, 401);
  assert.equal(answer.body.error.status, "UNAUTHENTICATED");
});
