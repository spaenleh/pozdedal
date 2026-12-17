# Pozdedal — agreed plan

A tile-laying maze & treasure card game (original set: 50 cards, 2 treasures each, ~25 treasure kinds × 4).
Our own art (SVG treasure icons); no reuse of the physical card illustrations.

## Rules (v1)

- **Cards**: a square grid mask of path/wall cells; treasures sit on path cells. Connectivity = BFS over the whole board.
- **Setup**: 4 random cards in a 2×2 in the middle; each player holds 2 cards. 2–4 players.
- **Lay**: strict grid, any of 4 rotations. Must share ≥1 side with the board, and ≥1 path must continue across a shared side. Mismatches elsewhere are fine.
- **Harvest** (optional, player-declared, missed = lost): the player selects target cards and presses Harvest.
  The source treasure is inferred: all targets must match the *same* treasure on the laid card (only one of its two treasures harvests per turn).
  Each target must be reachable by path on the board right after laying; after removing all targets together the board must still be one side-connected clump.
  Whole target cards are taken (their second treasure too). All-or-nothing.
- **Modes** (chosen per game): Normal: a wrong claim is explained, retry allowed. Easy: also outlines every card that belongs to at least one valid harvest (not which group is best). Hard: a wrong claim ends the turn with no harvest.
- **Take back**: in Easy and Normal, after laying (before harvesting or ending the turn) the player may pick the card up again and lay it elsewhere. Not in Hard.
- **Turn**: lay → optional harvest → draw back to 2. If no card can be laid: pass, keep hand.
- **End**: deck and hands empty, or every player still holding cards passed in a row. Most harvested cards wins; ties shared.
- **Visibility**: hands hidden; board, deck count and harvested piles public.

## Stack

- Pure functional engine (`Pozdedal.Engine.*`), called from Ash actions.
- One GenServer per live game; game persisted as a move log.
- Phoenix LiveView + PubSub, SVG board.
- Ash + AshPostgres for players, lobbies, games, card sets (`CardSet`/`Card`, seed/export `priv/card_sets/original.json`).
- Guests (nickname + invite link + cookie token to rejoin), spectators read-only, no turn timer. Accounts later.
- Self-hosted: Dockerfile (mix release) + docker-compose (app + Postgres), added in M4.

## Milestones

1. **M1** pure engine, test-first with toy cards; property tests for the one-clump invariant.
2. **M2** Phoenix/Ash skeleton + card editor; transcribe the 50 cards from the `close_*` photos, user verifies.
3. **M3** local hot-seat LiveView play.
4. **M4** online multiplayer (lobby, invite link, PubSub, rejoin) + Docker.
5. **M5** variants: random tiles, treasure counts, hand size, Easy/Hard modes, bot.

## Variants (M5, settled 2026-12-16)

- **Settings** (hot-seat setup form, or the host in the online lobby): cards from a card set or random cards; hand size 1–4 (default 2); mode Easy/Normal/Hard.
- **Random cards**: a fresh 5×5 set generated from the game seed: 30/50/70 cards, 1–3 treasures per card, 8–25 treasure kinds (kinds dealt evenly, never twice on a card). Each card has 2–4 doors (one per side, never in a corner) joined by corridors, sometimes split in two, sometimes a dead end. Online, the generated cards are stored on the match when it starts. Scoring stays "cards harvested".
- **Bot**: three levels, a game setting (default Casual). Expert tries every hand card × spot × rotation, keeps a lay allowing the largest harvest (random among ties) and always claims it; Casual weighs about a third of its lays and overlooks some harvests; Beginner lays at random and misses half its harvests. All claim only valid harvests and pass only when nothing fits. Plays after ~1 s. Hot-seat: any seat can be a bot (at least one person). Online: the host adds/removes bot seats in the lobby; the match server plays them.
