# Test Data and Local Supabase

Everything here runs against local Supabase (`supabase start`). Never run it
against staging or production.

## Environment

- Open Docker Desktop first (only the user can), then `supabase start`.
- After `supabase db reset`, GoTrue returns 500 for a few seconds. Wait until
  `curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:54321/auth/v1/health`
  prints `200`.
- If it stays at `502` while `docker ps` shows `supabase_auth_Shared-Schedule`
  healthy, Kong is still routing to the auth container's old IP (the reset
  restarts it with a new one). Run `docker restart supabase_kong_Shared-Schedule`.
- The simulator reaches `127.0.0.1:54321`; a real device doesn't. The Debug
  build reads `SUPABASE_URL` from `Config/Debug.xcconfig`.
- There's no local `psql`. Use the container:
  `docker exec -i supabase_db_Shared-Schedule psql -U postgres -d postgres`.
- Anon key for scripts: `supabase status -o env`, variable `ANON_KEY`.
- Mailpit (sign-up and password-reset OTP mails): http://127.0.0.1:54324.
  Studio: http://127.0.0.1:54323.
- Integration tests (`-parallel-testing-enabled NO`) need a `supabase db reset`
  first, because supplementary data breaks their assertions.

## Accounts from `supabase/seed.sql`

All passwords are `password123`. Reloaded by every `supabase db reset`.

| | Email | ID | Has |
|---|---|---|---|
| A | `test-teacher@example.com` | `a1b2c3d4-e5f6-7890-abcd-ef1234567890` | Owns Yoga Beginner |
| B | `test-teacher-b@example.com` | `b2c3d4e5-f6a7-8901-bcde-f23456789012` | No schedule, no membership |
| C | `test-student-c@example.com` | `c3d4e5f6-a7b8-9012-cdef-345678901234` | Member of Yoga Beginner |

- Yoga Beginner: `11111111-1111-1111-1111-111111111111`, Mon–Fri 09:00–18:00,
  1-hour slots.
- Invite code `ABCD1234`, valid for 7 days from the last `db reset`.

## Supplementary accounts (not in `seed.sql`)

Some checks need more than A–C. Copy the SQL below to the scratchpad, fill in
the dates, and load it after `db reset`. **Never add it to `seed.sql`.**

| | Email | ID | For |
|---|---|---|---|
| D | `test-student-d@example.com` | `d4e5f6a7-b8c9-0123-def0-456789012345` | "Another student": profile "Test Student D", Yoga member |
| E | `test-legacy-e@example.com` | `e5f6a7b8-c9d0-1234-ef01-567890123456` | Legacy account: **no `user_profiles` row**, Yoga member (email fallback, rename upsert) |
| F | `test-unverified-f@example.com` | `f6a7b8c9-d0e1-2345-f012-678901234567` | `email_confirmed_at = NULL` (login blocked with `Email not confirmed`) |

```sql
-- e2e supplementary data. Load after `supabase db reset`:
--   docker exec -i supabase_db_Shared-Schedule psql -U postgres -d postgres < fixtures.sql
-- Booking dates: pick weekdays after today, times in +08, inside 09:00–18:00.

WITH new_users(id, email, display_name, confirmed) AS (VALUES
  ('d4e5f6a7-b8c9-0123-def0-456789012345'::uuid, 'test-student-d@example.com',    'Test Student D', true),
  ('e5f6a7b8-c9d0-1234-ef01-567890123456'::uuid, 'test-legacy-e@example.com',     'Test Legacy E',  true),
  ('f6a7b8c9-d0e1-2345-f012-678901234567'::uuid, 'test-unverified-f@example.com', 'Test Unverified F', false)
)
INSERT INTO auth.users (
  id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
  created_at, updated_at, confirmation_token, email_change,
  email_change_token_new, recovery_token, raw_app_meta_data, raw_user_meta_data
)
SELECT id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       email, crypt('password123', gen_salt('bf')),
       CASE WHEN confirmed THEN now() END,
       now(), now(), '', '', '', '',
       '{"provider": "email", "providers": ["email"]}',
       jsonb_build_object('display_name', display_name)
FROM new_users
ON CONFLICT (id) DO NOTHING;

INSERT INTO auth.identities (
  id, user_id, provider_id, provider, identity_data,
  last_sign_in_at, created_at, updated_at
)
SELECT id, id, email, 'email',
       jsonb_build_object('sub', id::text, 'email', email),
       now(), now(), now()
FROM auth.users
WHERE id IN ('d4e5f6a7-b8c9-0123-def0-456789012345',
             'e5f6a7b8-c9d0-1234-ef01-567890123456',
             'f6a7b8c9-d0e1-2345-f012-678901234567')
ON CONFLICT (provider_id, provider) DO NOTHING;

-- E deliberately has no profile row.
INSERT INTO user_profiles (user_id, display_name) VALUES
  ('d4e5f6a7-b8c9-0123-def0-456789012345', 'Test Student D')
ON CONFLICT (user_id) DO NOTHING;

INSERT INTO memberships (schedule_id, user_id) VALUES
  ('11111111-1111-1111-1111-111111111111', 'd4e5f6a7-b8c9-0123-def0-456789012345'),
  ('11111111-1111-1111-1111-111111111111', 'e5f6a7b8-c9d0-1234-ef01-567890123456')
ON CONFLICT (schedule_id, user_id) DO NOTHING;

-- One 1-hour booking each for C, D, E. Replace YYYY-MM-DD.
INSERT INTO bookings (schedule_id, student_id, starts_at, ends_at, duration_seconds) VALUES
  ('11111111-1111-1111-1111-111111111111', 'c3d4e5f6-a7b8-9012-cdef-345678901234',
   'YYYY-MM-DD 10:00+08', 'YYYY-MM-DD 11:00+08', 3600),
  ('11111111-1111-1111-1111-111111111111', 'd4e5f6a7-b8c9-0123-def0-456789012345',
   'YYYY-MM-DD 13:00+08', 'YYYY-MM-DD 14:00+08', 3600),
  ('11111111-1111-1111-1111-111111111111', 'e5f6a7b8-c9d0-1234-ef01-567890123456',
   'YYYY-MM-DD 15:00+08', 'YYYY-MM-DD 16:00+08', 3600);
```

## Acting as another device

For "the other side sees it" checks, act as a second user from a script while
the simulator shows the first. Write it to the scratchpad, e.g.
`as_student.sh book|cancel <email> "YYYY-MM-DD HH:MM"`:

1. Get a token: `POST /auth/v1/token?grant_type=password` with
   `{"email": ..., "password": "password123"}` and header `apikey: $ANON_KEY`.
2. Book: `POST /rest/v1/rpc/book_slot` with
   `target_schedule_id`, `target_starts_at`, `target_ends_at`,
   `target_duration_seconds` (times as `YYYY-MM-DDTHH:MM:00+08:00`).
3. Cancel: find the ID with
   `GET /rest/v1/bookings?select=id&schedule_id=eq.<id>&starts_at=eq.<time>`,
   then `POST /rest/v1/rpc/cancel_booking` with `target_booking_id`.

Send both `apikey: $ANON_KEY` and `Authorization: Bearer <token>`. URL-encode
`+` in query strings as `%2B`.

Quote the RPC response in the report as evidence that the action happened.
