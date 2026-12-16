const assert = require("node:assert/strict")
const fs = require("node:fs")
const vm = require("node:vm")
const ui = {}
vm.runInNewContext(fs.readFileSync("Display.js", "utf8"), ui)
const bad = '<img src="https://example.invalid/t">\x00<b>foo</b>'
assert.equal(ui.safe(bad), '‹img src="https://example.invalid/t"›‹b›foo‹/b›')
assert.equal(ui.safe("x".repeat(1024)).length, 256)
for (const file of fs.readdirSync(".").filter(name => name.endsWith(".qml"))) {
  const source = fs.readFileSync(file, "utf8")
  for (const line of source.split("\n")) {
    if (line.includes("tooltipText:")) assert.match(line, /Display\.safe\(/, file)
  }
  if (/\bText\s*\{/.test(source)) assert.match(source, /textFormat: Text\.PlainText/, file)
}
for (const language of fs.readdirSync("i18n")) {
  const catalog = JSON.parse(fs.readFileSync("i18n/" + language, "utf8"))
  const tooltip = catalog.tooltip.replace("%1", bad).replace("%2", bad)
  assert.doesNotMatch(ui.safe(tooltip), /[<>\x00]/)
}
