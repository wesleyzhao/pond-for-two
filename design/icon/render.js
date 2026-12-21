// Renders pond-icon.svg to pond-icon-1024.png (no transparency, no rounded corners: iOS masks it).
//   node design/icon/render.js
const { chromium } = require('playwright')
const fs = require('fs')
const path = require('path')

;(async () => {
  const svg = fs.readFileSync(path.join(__dirname, 'pond-icon.svg'), 'utf8')
  const browser = await chromium.launch()
  const page = await browser.newPage({ viewport: { width: 1024, height: 1024 }, deviceScaleFactor: 1 })
  await page.setContent(`<html><body style="margin:0">${svg}</body></html>`)
  await page.screenshot({ path: path.join(__dirname, 'pond-icon-1024.png'), clip: { x: 0, y: 0, width: 1024, height: 1024 } })
  await browser.close()
})()
