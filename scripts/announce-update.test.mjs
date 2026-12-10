import assert from "node:assert/strict";
import {test} from "node:test";
import {parseArgs, pushPayload, recipients} from "./announce-update.mjs";

test("only people who turned App news on get it", () => {
  const tokens = [
    {id: "on", token: "a"},
    {id: "off", token: "b"},
    {id: "social-only", token: "c"},
    {id: "no-prefs", token: "d"},
  ];
  const prefs = [
    {id: "on", app_news: true},
    {id: "off", app_news: false},
    {id: "social-only", reactions: true},
  ];
  assert.deepEqual(recipients(tokens, prefs).map((t) => t.id), ["on"]);
});

test("the push says what it was given and opens the App Store", () => {
  // "update" is the route PushRoute (Swift) turns into .appStore.
  assert.deepEqual(pushPayload({title: "t", body: "b"}), {
    aps: {alert: {title: "t", body: "b"}, sound: "default"},
    route: "update",
  });
});

test("nothing is sent without --send, and a title and body are required", () => {
  assert.equal(parseArgs(["--title", "t", "--body", "b"]).send, false);
  assert.equal(parseArgs(["--title", "t", "--body", "b", "--send"]).send, true);
  assert.throws(() => parseArgs(["--title", "t"]));
});
