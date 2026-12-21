# 07. Getting Started (Windows 11 — Lightweight Setup)

## Machine Requirements
- Node.js 20+ (verified: `v24.19.0`)
- npm 10+ (verified: `11.17.0`)
- Git (verified: `2.55.0`)
- **No Docker required** — connects directly to Supabase Cloud.

## 1. Install Dependencies
From the `plaz/` directory:

```powershell
npm install
```

## 2. Configure Environment Variables
Copy the template into `apps/admin/.env.local`:

```powershell
Copy-Item .env.example apps\admin\.env.local
```

Update `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_ANON_KEY` with your Supabase Cloud project values (see [05-supabase-integration-plan.md](05-supabase-integration-plan.md)).

## 3. Run Checks & Tests

```powershell
npm test
npm run typecheck
npm run build:admin
```

## 4. Start the Admin Portal

```powershell
npm run dev:admin
```

Open `http://localhost:3000`.

- If Supabase Cloud credentials are configured: sign in with your `super_admin` account.
- If Supabase Cloud is not yet configured: in development mode you will see a clear **Supabase Not Connected** notice on `/login` and an optional **Preview Admin Shell (Read-only, No Data)** link so you can inspect the layout and navigation immediately.

## Memory Tips for 8 GB RAM
- Run only one Next.js app dev server at a time (`npm run dev:admin`).
- Avoid running local Docker/Supabase Studio stacks.
- Use VS Code / editor extensions sparingly during builds.
