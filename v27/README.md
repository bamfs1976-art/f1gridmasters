# Grid Masters 2027 rebuild

Separate from the live 2026 app. Nothing in this folder touches the live game
or its Supabase project (`knodunjnsxelmpziupwk`).

- Database: Supabase project `f1gridmasters-2027` (`hvmowagjznrgbkhwzcuy`, eu-west-2)
- Proposal: F1 Grid Masters 2027 redesign proposal (Claude doc, 3 Dec 2026)

## Decisions (3 Dec 2026)

| Decision | Choice |
| --- | --- |
| Pick order | Random draw before round 1. Then everyone moves up one place each race and the first picker goes to the back, as in 2026. Anthony calls this the snake. It does not reverse. |
| No submission | Lowest-rated driver still free, after everyone else has picked (current form rating) |
| Short list, all taken | Highest-rated driver still free, at the player's own turn |
| Predictions | Dropped |
| Sprints | Not scored |
| Deadline | Thursday 21:00 Europe/London before each race |
| Reminders | WhatsApp only, with personal player links |
| Player access | Personal link per player, no passwords |
| Admin access | Supabase magic-link sign-in |
| GP Bet | Out of scope |

## Rules for this folder

- Every table has RLS on and no direct grants. All writes go through RPCs.
- Migrations live in `supabase/migrations`, numbered, one concern each.

## App screens (31 Dec 2026)

The player app follows Gameweek Edge's Home: a picture first (the starting grid),
one big clear number, plain sentence headings, detail one tap down.

- Tabs: Home, My picks, Table (with past seasons), Races, More.
- Home needs migration 019 (`get_home_feed`) for driver form, coming races and
  confirmed players. Without it those sections stay hidden and the rest works.
- Cars are a plain drawing in team colours. No F1 logos, photos or real liveries.
- Red is for actions, teal is for you, amber is for "do this". Dark by default,
  light in More.
- `python3 v27/tools/screenshots.py` renders every screen with sample data and
  reports sideways scroll, text under 13px, targets under 44px and contrast under 4.5:1.
- Auto picks use `driver_form`, filled as each race is resolved (migration 020):
  average points over the last five races, ties split by points over the last 24.
