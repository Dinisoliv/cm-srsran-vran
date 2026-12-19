# Pitch slides (T32)

`pitch.odp` (and `pitch.pdf`) is built by `build_slides.js` from the charts in [`../analysis/charts/`](../analysis/charts/) (T30) and the numbers in [`../docs/t31_4g_vs_5g.md`](../docs/t31_4g_vs_5g.md) (T31). Each slide has a short speaker script in its notes.

```bash
cd slides && npm install    # once: pptxgenjs
npm run build               # writes pitch.odp and pitch.pdf (needs LibreOffice: soffice)
```

Edits made by hand in LibreOffice Impress are lost on the next build: change `build_slides.js` instead, or stop using the script.

Title, 15 content slides (~10 min), a live-demo slide that lists what the 5G demo shows, and 7 backup slides after a "Backup" divider: 47 pages in all. After each content slide and each backup slide comes a "How it is set up" slide (T36, text in `setup_content.js`) with three columns: the configuration files, what we built, and what the tools already did, plus the command that reproduces the slide. Design: graphite and teal (teal is the only accent; 4G blue and 5G orange only where they mean 4G and 5G, as in the charts), Cambria titles and Calibri text, a topic label above each title, key numbers in bold teal, and a radio-signal motif on the dark slides. The colours and fonts are constants at the top of `build_slides.js`.
