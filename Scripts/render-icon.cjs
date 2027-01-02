// Offline only. Keep the approved geometry and the neutral materials identical across colors.
const { readFileSync, writeFileSync, mkdirSync, copyFileSync } = require('node:fs')
const { Resvg } = require('@resvg/resvg-js')
const out = process.argv[2]
const master = readFileSync('Design/AppIconVariants/MenuWish.svg', 'utf8')
const names = ['green', 'orange', 'blue', 'purple', 'pink']
const palette = [
  ["#00a958", "#f04d00", "#0074f5", "#773aea", "#ea1262"],
  ["#36c74e", "#ff8c12", "#0aaafa", "#a65bfc", "#ff5483"],
  ["#a2e825", "#ffd328", "#31e8ff", "#e48bff", "#ffb06e"],
  ["#e4fa68", "#ffec91", "#98faff", "#ffccff", "#ffe5a5"],
  ["#bce72c", "#ffc332", "#42e3f8", "#e396ff", "#ffb283"],
  ["#b2df30", "#ffb027", "#23d3ee", "#d87af8", "#ff9c78"],
  ["#19a762", "#ff8e33", "#238cf7", "#956bf9", "#fa6c95"],
  ["#008561", "#e6550d", "#0860d7", "#7044db", "#ea2867"],
  ["#004632", "#a4330b", "#003191", "#441d98", "#a41251"],
  ["#9cec7e", "#ffca51", "#6ddfff", "#cda4ff", "#ff9abe"],
  ["#72d66e", "#ffaa2b", "#47beff", "#af80ff", "#ff72a6"],
  ["#29b95c", "#ff7804", "#1595f6", "#8b56f5", "#ff4086"],
  ["#00211a", "#4e170d", "#061741", "#1c1149", "#520d39"],
  ["#59af64", "#ea912e", "#409ede", "#a071da", "#ed7199"],
  ["#659300", "#e57d05", "#1495e4", "#a940da", "#ed6256"],
  ["#006a38", "#b22a00", "#034baa", "#4c17a5", "#a60349"],
]

function raster(svg, size) {
  return new Resvg(svg, { fitTo: { mode: 'width', value: size } }).render().asPng()
}

for (const [i, name] of names.entries()) {
  const svg = master.replace(/#[a-f0-9]{6}/g, color => palette.find(row => row[0] === color)?.[i] ?? color)
  const doc = out + '/' + name + '.icon'
  mkdirSync(doc + '/Assets', { recursive: true })
  copyFileSync('MenuWish/AppIcon2026Corners.icon/icon.json', doc + '/icon.json')
  // Preserve the SVG gradients. Rasterize only the mouse for Composer's unsupported blur filters.
  const background = svg.slice(0, svg.indexOf('<defs>')) + '<defs>' +
    svg.slice(svg.indexOf('<linearGradient id="item-base"'), svg.indexOf('<g id="mouse">')) + '</svg>'
  const mouse = svg.slice(0, svg.indexOf('</defs>')) + '</defs>' + svg.slice(svg.indexOf('<g id="mouse">'))
  writeFileSync(doc + '/Assets/Background.svg', background)
  writeFileSync(doc + '/Assets/Mouse.png', raster(mouse, 1024))
  writeFileSync(out + '/' + name + '.png', raster(svg, 2048))
}
