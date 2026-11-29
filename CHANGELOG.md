# PriceTrail

## 0.1.0 (2026-11-29)

First release.

- Any auction house item: search by name (QuestieDB's names when installed), ID or link, or alt-click an
  item while the auction house is closed.
- History graph: daily lowest price, the spread to the day's highest low, the full-scan median listing and
  the quantity for sale; 7, 30, 90 days or all; hover a day for its numbers.
- Listings graph: the latest full scan's price ladder; hover a price for the quantity up to it and what
  buying it all costs.
- Breakdown: lowest, highest, average and median daily low, now against the average, weekly trend,
  volatility, vendor price and the net over vendor after the 5% AH cut.
- Full-scan breakdown: listings, items for sale, sellers (and your listings), bid-only listings, cheapest,
  10th percentile, median, average, most expensive, depth within 5% and 20% of the cheapest.
- Keeps its own copy of Auctionator's price history: 60 days by default, 21 to 120 with
  **Keep prices for** or `/pt keep <days>`.
- Guild sync: asks the guild and group about an item when you open it; **Sync with guild** fetches
  everything newer than your last scan. Only your own prices are sent; received prices are kept apart.
