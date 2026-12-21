'use client';

import { useState, type FormEvent } from 'react';
import { registerSchema } from '@plaz/validation';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

export default function CustomerRegisterPage() {
  const [fullName, setFullName] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [msg, setMsg] = useState<string | null>(null);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    const parsed = registerSchema.safeParse({ fullName, email, password });
    if (!parsed.success) return setMsg(parsed.error.issues[0]?.message ?? 'Invalid input');
    if (!isSupabaseConfigured()) {
      return setMsg('Validation passed! Connect Supabase Cloud in apps/customer/.env.local to register.');
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const { error } = await supabase.auth.signUp({
      email: parsed.data.email,
      password: parsed.data.password,
      options: { data: { full_name: parsed.data.fullName } },
    });
    setMsg(error ? error.message : 'Account created! Check your email to verify your account.');
  }

  return (
    <div className="mx-auto max-w-md">
      <div className="plaz-panel p-7">
        <h1 className="text-xl font-semibold text-white">Create PLAZ Account</h1>
        {msg && (
          <div className="mt-4 rounded-lg border border-sky-400/30 bg-sky-500/10 p-3 text-xs text-sky-100">
            {msg}
          </div>
        )}
        <form onSubmit={onSubmit} className="mt-5 space-y-4">
          <input
            placeholder="Full Name"
            required
            value={fullName}
            onChange={(e) => setFullName(e.target.value)}
            className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2.5 text-sm text-white"
          />
          <input
            type="email"
            placeholder="Email address"
            required
            value={email}
            onChange={(e) => setEmail(e.target.value)}
            className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2.5 text-sm text-white"
          />
          <input
            type="password"
            placeholder="Password (min 8 chars)"
            required
            value={password}
            onChange={(e) => setPassword(e.target.value)}
            className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2.5 text-sm text-white"
          />
          <button
            type="submit"
            className="w-full rounded-lg bg-blue-600 py-2.5 text-sm font-semibold text-white hover:bg-blue-500"
          >
            Register
          </button>
        </form>
      </div>
    </div>
  );
}
