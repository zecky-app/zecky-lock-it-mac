# The value of a balance: how Lock it gets the ZEC price

The shared spec for Lock it Mac and Lock it Windows. 30 Nov 2026; built in
Lock it Mac build 17 (`ZeckyLockIt/PriceFeed.swift`). Off unless the owner chooses a currency (Settings ›
Display › Value), as today.

## Why

CoinGecko alone, asked over Tor, often refuses: its keyless API allows
about 5 calls per minute per IP address, shared by everyone on that address
[CG], and a Tor exit is shared by many. Seen 29 Nov 2026: no value with Tor
sending on, a value with it off.

## Measured over Tor (30 Nov 2026, through Lock it's own Arti)

| Source | Answers over Tor | USD | EUR | BTC |
|---|---|---|---|---|
| CoinPaprika `api.coinpaprika.com/v1/tickers/zec-zcash?quotes=USD,EUR,BTC` | 3 of 3 | yes | yes | yes |
| Kraken `api.kraken.com/0/public/Ticker?pair=ZECUSD,ZECEUR` | 3 of 3 | yes | yes | no pair (ZECXBT unknown) |
| Coinbase `api.coinbase.com/v2/exchange-rates?currency=ZEC` | 3 of 3 | yes | yes | yes |
| CoinGecko `api.coingecko.com/api/v3/simple/price?ids=zcash&vs_currencies=usd,eur,btc` | 2 of 3 (one 429) | yes | yes | yes |

The four agreed within about 0.15%. None needs an account or a key
[CP] [CB].

## Privacy

- Over Tor only while Tor sending is on (the default); never in the clear by
  itself. With Tor sending off, the price goes direct, as today.
- The same question from every Lock it: always all currencies a source
  offers (USD, EUR, BTC), so no source learns which currency was chosen.
- No account, key, cookie or cache; an ephemeral session; no identifying
  headers. Nothing about a wallet is ever part of a price request.
- Apart from wallet traffic: price requests use the engine's separate Tor
  client for HTTP, never a payment's or the wallet sync's circuits.
  Every request has a Tor circuit of its own: the engine makes an isolated
  client per HTTP request (`httpTor.isolatedClient()` in
  `SDKSynchronizer.httpRequestOverTor`, read 3 Dec 2026), so two sources in
  one round never share a circuit. By chance the exit relay can still be
  the same; then it learns only that someone over Tor asked the ZEC price.
  (Written as "not yet" before 3 Dec: that was wrong, the engine already
  did this.)
- Rounds about every 15 minutes, with a random spread of a few minutes, so
  requests form no recognisable pattern.

## Accuracy

- Each round asks two different sources, picked at random among those that
  offer the chosen currency (BTC: CoinPaprika, Coinbase, CoinGecko).
- A price is accepted only when the two agree within 2%; the value shown is
  their average.
- If they disagree, a third source is asked; if two of the three agree
  within 2%, their average is accepted. Otherwise nothing new is accepted.
- If only one source answers, nothing new is accepted.

## Load and refusals

- Random pick, so no single source carries every Lock it.
- A source that refuses (429, a Tor block, an error, an answer that does not
  parse) is skipped on that computer for an hour.
- About two requests per 15 minutes per Lock it, fewer than today's one per
  5 minutes.

## What the owner sees

- Always the last accepted price, kept across restarts (only a price per
  currency and its time; nothing about a wallet).
- Up to an hour old: "≈ $751.07". Older: a muted age, "≈ $751.07 · 3 h ago".
- Before the first accepted price (a new install): no value line yet, as
  with Value off. No error texts.
- Settings › Display: which sources agreed and when, e.g. "From CoinPaprika
  and Coinbase, over Tor, 10:42".

## Same on Windows

Lock it Windows implements this file as written: the same sources, URLs,
parsing, rules and texts. A change here is a change for both.

## Sources

- [CG] CoinGecko, keyless public API: https://docs.coingecko.com/docs/keyless-public-api
- [CP] CoinPaprika, REST API introduction: https://docs.coinpaprika.com/api-reference/rest-api/introduction
- [CB] Coinbase, exchange rates: https://docs.cdp.coinbase.com/coinbase-app/track-apis/exchange-rates
- [KR] Kraken, REST rate limits: https://docs.kraken.com/exchange/guides/rest/ratelimits
