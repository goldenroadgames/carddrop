# CardDrop postmark (reuse for marketing)

- `postmark.svg`: the postmark on its own (double ring, "CARDDROP / date / year", four wavy cancel lines), thin black at 72%.
  Units are relative to the wordmark font size (= 100). The date is editable text (set in Helvetica Bold).
- `postcard_watermark_preview.png`: the white 3:2 postcard with the blue wordmark and the postmark above it (the "postcard" share watermark style).
- `top_strip_mockup.png`: the white strip above the photo with the pinstripe postcard (tried, not used).
- In code: `drawPostcard` in `CardDrop/Views/MyCards/SentCardDetailSheet.swift` (iOS) and the `'postcard'` branch of `drawWatermark` in `web/app/card/[id]/CardView.tsx` (web, not used for sharing). The `.postcard` watermark style is kept behind `watermarkStyle` / `WATERMARK_STYLE`.
- The sticker-shaped backing is in `../wordmark_sticker/`.
