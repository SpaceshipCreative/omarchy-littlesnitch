// Omarchy owns the tooltip's text renderer. Keep markup and controls out of it.
function safe(value) {
  return String(value || "").slice(0, 256).replace(/[<>\u0000-\u0008\u000b-\u001f\u007f]/g,
    c => c === "<" ? "‹" : c === ">" ? "›" : "")
}
