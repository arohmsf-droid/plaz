# 05. Supabase Cloud Integration Plan

Because the development machine is a Windows 11 laptop with 8 GB RAM, PLAZ uses **Supabase Cloud** during Phase 1–7 to avoid running heavy Docker containers locally.

## Step-by-Step Cloud Provisioning

1. Create a new Supabase Cloud project (recommended region: `ap-south-1` Mumbai for India low-latency).
2. Under **Project Settings → API**, copy:
   - Project URL → `NEXT_PUBLIC_SUPABASE_URL`
   - Publishable / Anon key → `NEXT_PUBLIC_SUPABASE_ANON_KEY`
   - Keep **Service Role key** ONLY in Supabase Edge Function secrets (never inside `apps/admin/.env.local`).
3. Verify extensions in **Database → Extensions**: `pgcrypto`, `postgis`, `citext`.
4. Run migrations in order (`00001` through `00008`) via either:
   - Supabase Dashboard **SQL Editor**, or
   - Supabase CLI linked to your cloud project (`npx supabase link` then `npx supabase db push`).
5. Run `supabase/seed/seed.sql` to populate the 4 initial categories, verification badge definitions, baseline subscription tiers, and system settings.
6. Create Storage buckets listed in `docs/04-security-and-rls.md`.
7. Create your first founder account in **Authentication → Users**, then grant `super_admin` in SQL Editor:

```sql
INSERT INTO public.user_roles (user_id, role)
SELECT id, 'super_admin'::public.plaz_role
FROM auth.users
WHERE email = 'FOUNDER_EMAIL_HERE'
ON CONFLICT DO NOTHING;
```

## Planned Realtime Channels (Later Phases)
- `orders:admin` — Live order status stream in Admin Portal (Phase 2/5).
- `hub:<hub_id>:intake` — Hub receiving queue updates (Phase 5).
- `delivery:<partner_id>:assignments` — Live pickup & delivery dispatch (Phase 7).
