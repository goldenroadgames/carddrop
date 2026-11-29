# Wordmark sticker (white backing behind the shared wordmark)

One white shape that traces the whole "CardDrop" wordmark (Card + the dropped Drop) like a die-cut sticker:
letters merged into one object, gaps between letters closed, every hole filled, then grown by the halo.

- `wordmark_sticker.svg` / `sticker_path.txt`: the finished outline (straight segments, SVG path data). Units are
  1/1000 of the font size; origin = left end of the baseline of "Card"; y points down; "Drop" sits 250 lower.
  Scale it by fontSize/1000 and place it at the baseline-left of "Card".
- Used in the app by `Views/Shared/WordmarkSticker.swift` (path string pasted in) and drawn in
  `CardImageSharing.watermarked` (`SentCardDetailSheet.swift`); on the web by `web/app/lib/wordmarkSticker.ts`
  (path string pasted in) and drawn in `drawWatermark` (`web/app/card/[id]/CardView.tsx`).
- To regenerate (e.g. a thicker halo): `swiftc dump.swift -o dump && ./dump <path to Inter-ExtraBold.ttf> contours.json`
  (macOS; dumps the letter outlines with CoreText), then `pip install shapely` and
  `python3 sticker.py 60 50` (60 = gaps up to 120 closed between letters, 50 = halo, both in 1/1000 em), then paste the new
  `sticker_path.txt` text into the two constants above (and update the SVG). `preview.swift` renders a test image:
  `swiftc preview.swift -o preview && ./preview <font.ttf> out.png sticker_path.txt`.
- Chosen 24Nov26 (close 60, halo 50). A straight-edged variant (flat lines across the short letters) was tried and rejected.
