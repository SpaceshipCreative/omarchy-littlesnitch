import QtQuick
import qs.Commons
import qs.Commons as Commons

Canvas {
  id: plot
  property var samples: []
  property color down: Commons.Color.accent
  property color up: Commons.Color.popups.text
  property color denied: Commons.Color.urgent
  property bool compact: false
  property bool meter: false
  property int cursor: -1
  readonly property bool mirrored: LayoutMirroring.enabled
  onSamplesChanged: requestPaint()
  onDownChanged: requestPaint()
  onUpChanged: requestPaint()
  onDeniedChanged: requestPaint()
  onCursorChanged: requestPaint()
  onMeterChanged: requestPaint()
  onMirroredChanged: requestPaint()
  onVisibleChanged: if (visible) requestPaint()
  onPaint: {
    const ctx = getContext("2d")
    ctx.clearRect(0, 0, width, height)
    const n = samples.length
    if (meter) {
      for (let i = 0; i < 2; ++i) {
        const x = (mirrored ? 1 - i : i) * width / 2
        const bytes = samples[0] ? samples[0][i] : 0
        const levels = Math.min(6, Math.ceil(Math.log10(bytes + 1) * 0.75))
        ctx.fillStyle = i ? up : down
        for (let j = 0; j < 6; ++j) {
          ctx.globalAlpha = j < levels ? 1 : 0.22
          ctx.fillRect(x, height - (j + 1) * height / 6, width / 2 - 1, height / 6 - 1)
        }
      }
      ctx.globalAlpha = 1
      return
    }
    const mid = Math.floor(height / 2)
    ctx.fillStyle = up
    ctx.globalAlpha = 0.28
    ctx.fillRect(0, mid, width, 1)
    if (!compact) {
      ctx.globalAlpha = 0.1
      for (let m = 1; m < 5; ++m) ctx.fillRect(Math.floor(width * m / 5), 0, 1, height)
    }
    ctx.globalAlpha = 1
    if (!n) return
    // Group samples on narrow bars so even single peaks have a full pixel.
    const count = Math.max(1, Math.min(n, Math.floor(width)))
    let peak = 1
    for (let s of samples) peak = Math.max(peak, s[0], s[1])
    for (let i = 0; i < count; ++i) {
      const index = mirrored ? count - 1 - i : i
      const left = Math.floor(width * index / count)
      const w = Math.max(1, Math.floor(width * (index + 1) / count) - left - (compact ? 0 : 1))
      let rx = 0, tx = 0, blocked = 0
      for (let j = Math.floor(i*n/count); j < Math.floor((i+1)*n/count); ++j) {
        rx = Math.max(rx, samples[j][0])
        tx = Math.max(tx, samples[j][1])
        blocked += samples[j][2]
      }
      if (i === cursor) {
        ctx.fillStyle = up
        ctx.globalAlpha = 0.18
        ctx.fillRect(left, 0, w, height)
        ctx.globalAlpha = 1
      }
      // Use the same square-root scale on both sides to keep small transfers visible.
      if (tx > 0) {
        const h = Math.max(1, Math.round((mid - 1) * Math.sqrt(tx / peak)))
        ctx.fillStyle = up
        ctx.fillRect(left, mid - h, w, h)
      }
      if (rx > 0) {
        ctx.fillStyle = down
        ctx.fillRect(left, mid + 1, w, Math.max(1, Math.round((mid - 1) * Math.sqrt(rx / peak))))
      }
      if (blocked > 0) {
        ctx.fillStyle = denied
        ctx.fillRect(left, mid - 1, w, 3)
      }
    }
  }
}
