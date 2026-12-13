# Pitch slides (T32)

`pitch.pptx` (and `pitch.pdf`) is built by `build_slides.js` from the charts in [`../analysis/charts/`](../analysis/charts/) (T30) and the numbers in [`../docs/t31_4g_vs_5g.md`](../docs/t31_4g_vs_5g.md) (T31). Each slide has a short speaker script in its notes.

```bash
cd slides && npm install    # once: pptxgenjs
npm run build               # writes pitch.pptx
soffice --headless --convert-to pdf pitch.pptx
```

Edits made by hand in PowerPoint are lost on the next build: change `build_slides.js` instead, or stop using the script.

16 main slides (~10 min, then the live 5G demo) and 7 backup slides after a "Backup" divider. The design is kept plain for now.
