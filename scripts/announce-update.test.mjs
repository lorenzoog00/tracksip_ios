import assert from "node:assert/strict";
import {test} from "node:test";
import {parseArgs, recipients} from "./announce-update.mjs";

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

test("nothing is sent without --send, and a title and body are required", () => {
  assert.equal(parseArgs(["--title", "t", "--body", "b"]).send, false);
  assert.equal(parseArgs(["--title", "t", "--body", "b", "--send"]).send, true);
  assert.throws(() => parseArgs(["--title", "t"]));
});
