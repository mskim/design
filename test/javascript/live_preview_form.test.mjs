import { test } from "node:test"
import assert from "node:assert/strict"
import { withoutFiles } from "../../app/javascript/design-controllers/design/live_preview_form.js"

test("withoutFiles drops every chosen file, empty or not, and keeps the fields", () => {
  const data = new FormData()
  data.append("document_design[page_bg_fit]", "fit")
  data.append("document_design[page_bg_image]", new File([ "png bytes" ], "bg.png", { type: "image/png" }))
  data.append("document_design[heading_bg_image]", new File([], ""))
  data.append("authenticity_token", "t")

  assert.equal(withoutFiles(data), data)
  assert.deepEqual([ ...data.keys() ], [ "document_design[page_bg_fit]", "authenticity_token" ])
  assert.equal(data.get("document_design[page_bg_fit]"), "fit")
})
