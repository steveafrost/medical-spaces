# Medical Spaces

Static browser tool for restoring missing spaces in medical text, using an embedded local vocabulary. All processing happens in the browser; no backend or network API is part of the page.

## Source and provenance

This repository is a **static export recovered from the production Vercel deployment** for [medical-spaces.vercel.app](https://medical-spaces.vercel.app/).

- Vercel project: `medical-spaces` (`steve-frosts-projects`), now connected to this GitHub repository with production branch `main`; the initial import came from deployment source `drop`.
- Production deployment used for initial recovery: `dpl_AjCP7roM8bNBAA1LgviFaDGCGzoK` (the live deployment changed once during the import; this repository was updated to the newer production deployment, then the footer was updated in this repository).
- The initial deployment contained exactly these three source files, which matched the live production responses byte-for-byte at retrieval:
  - `index.html` SHA-256 `661b57dc1dabfd101fe0e53b92ce4beb0749e393788a83b29aaa1c6220fac6dc`
  - `sources.html` SHA-256 `ab4aa54fbce861558352b8693a165a0f40c310e58393a0d24dda735fbe954556`
  - `vercel.json` SHA-256 `b7ac692cabf466958904ac0c9d7064339b599fdb01a96fd29a2c923df45a10c4`

Favicon assets in the repository reuse the header icon artwork and colors: `favicon.svg` (scalable), `favicon-16x16.png`, `favicon-32x32.png`, and `favicon.ico` (16/32/48).

**Limitation:** no original generator, dataset-build scripts, tests, or local source checkout were found on the Mac or in the Vercel project. This is the working static site as deployed, not the original authoring pipeline. There is no build step in this repository.

## Run locally

No dependencies or build step are required.

```bash
python3 -m http.server 4173 --bind 127.0.0.1
```

Open <http://127.0.0.1:4173/>. The sources page is at <http://127.0.0.1:4173/sources.html>.

`vercel.json` supplies the production Content-Security-Policy and security headers when hosted on Vercel. Python's local preview server serves the files but does not apply those headers. If `index.html` changes, its inline script hash in `vercel.json` must be updated to match.

## Privacy and licensing

The page keeps entered text in the browser until cleared or closed; processing is local. The site host receives the initial page request. This is a spelling aid, not clinical validation. See `sources.html` for source attribution, licensing and terms, including the SPECIALIST Lexicon, RxNorm and openFDA NDC notices. Keep those notices with any redistribution.
