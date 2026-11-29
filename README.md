# PriceTrail

**Price history, graphs and a full listing breakdown for any auction house item, from Auctionator's scans, shared with your guild.**

[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
[![Release](https://img.shields.io/github/v/release/SokratisV/PriceTrail)](https://github.com/SokratisV/PriceTrail/releases/latest)
![WoW](https://img.shields.io/badge/WoW-Forever-f8b700)
![Interface](https://img.shields.io/badge/interface-16001-555)

> **Requires [Auctionator](https://www.curseforge.com/wow/addons/auctionator).** Every price comes from
> Auctionator's scans: its price history, its full scans, its current prices. PriceTrail only reads them
> and never changes anything of Auctionator's.

> **Client support.** Built for **WoW Forever** (interface `16001`) and loads on the **TBC Classic /
> Anniversary** client (`20505`) too. Forever serves Classic content from the Midnight 12.x client, so
> every call that moved is feature-detected rather than switched on project id.

Open the window with `/pt` (or `/pricetrail`). Search for any item on the left, by name, ID or link, or
alt-click an item anywhere while the auction house is closed.

## Features

- **History graph.** Shows the day's lowest price, the spread up to the day's highest low, the median
  listing from full scans, and the quantity for sale. Ranges are 7, 30 or 90 days, or all. Hover a day to
  see its numbers.
- **48-hour view.** The **48h** range shows every one of your full scans from the last 48 hours as its own
  point, so you can see the price move within a day.
- **Several scans a day.** A day keeps the lowest price of all its scans, the highest of their lows, and the
  most items seen for sale; its median comes from the day's biggest full scan.
- **Listings graph.** The price ladder from the latest full scan, showing how many items sit at each
  price. Hover a bar to see the quantity up to that price and what buying all of it would cost.
- **Breakdown.** Lowest, highest, average and median daily low, the current price against the average, the
  weekly trend, volatility, the vendor price, and what you net over vendor after the 5% auction house cut.
- **Full-scan breakdown.** Listings, items for sale, sellers (and how many listings are yours), bid-only
  listings, cheapest, 10th percentile, median and average by quantity, most expensive, and how many items
  sit within 5% and 20% of the cheapest.
- **A longer memory.** Auctionator forgets prices after 21 days by default. PriceTrail keeps its own copy for
  60 days by default; set anything from 21 to 120 days with **Keep prices for** at the top of the window,
  or `/pt keep <days>`.
- **Guild sync.**
  - Opening an item asks your guild and group for newer prices of it.
  - **Sync with guild** fetches every price newer than your own last scan, up to a week back. One
    guildmate sends them in the background.
  - Only your own prices are ever sent. Prices you receive are stored apart from yours, checked for sane
    values, and never written into Auctionator.
  - Days with only guild prices are drawn in blue. On a day you have prices too, the guild's are combined
    with yours the same way as your own scans; those days get a blue ring.
  - Every part can be switched off from the bottom of the window.

## Commands

| Command | |
|---|---|
| `/pt` | open or close the window |
| `/pt <name, ID or link>` | open an item |
| `/pt sync` | fetch the guild's prices since your last scan |
| `/pt status` | which guildmates run PriceTrail |
| `/pt keep <21-120>` | how many days of prices to keep |

The listing breakdown needs a **full scan**: use the Full Scan button in Auctionator's tab at the auction
house. The price history also fills in from Auctionator's ordinary searches.

## Saved data

PriceTrail keeps one saved table, `PriceTrailDB`: your settings, the price archive per realm and faction,
the latest full-scan breakdown of each item, and prices received from guildmates. The sync keeps to the
addon-message limit (a burst of 10, then about one message a second) and pauses in combat, so a big sync
takes a few minutes.

## Install

Install **Auctionator** and PriceTrail, then restart the game (a reload is not enough the first time).

## License & credits

[MIT](LICENSE). Prices are read at runtime from [Auctionator](https://github.com/Auctionator/Auctionator)
through its public API, its full-scan event and its saved price table; none of Auctionator's code is
copied into PriceTrail. Item names come from QuestieDB when it is installed. The look follows FlareUI's,
and nothing of FlareUI's is copied: its art is only referenced when FlareUI is installed.
