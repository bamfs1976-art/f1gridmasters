# Grid Masters 2027 rebuild

Separate from the live 2026 app. Nothing in this folder touches the live game
or its Supabase project (`knodunjnsxelmpziupwk`).

- Database: Supabase project `f1gridmasters-2027` (`hvmowagjznrgbkhwzcuy`, eu-west-2)
- Proposal: F1 Grid Masters 2027 redesign proposal (Claude doc, 3 Dec 2026)

## Decisions (3 Dec 2026)

| Decision | Choice |
| --- | --- |
| Pick rotation | Snake: draft order reverses each race |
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
