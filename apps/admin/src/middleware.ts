import { createServerClient, type CookieOptions } from '@supabase/ssr';
import { NextResponse, type NextRequest } from 'next/server';
import { ADMIN_PORTAL_ROLES, type PlazRole } from '@plaz/types';
import { DEV_PREVIEW_COOKIE, isDevPreviewAllowed } from '@/lib/auth-mode';

type CookieToSet = { name: string; value: string; options: CookieOptions };

function getSupabaseEnv() {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL?.trim();
  const anonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY?.trim();
  if (
    !url ||
    !anonKey ||
    url.includes('YOUR_PROJECT_REF') ||
    anonKey.includes('YOUR_SUPABASE_ANON_KEY')
  ) {
    return null;
  }
  return { url, anonKey };
}

export async function middleware(request: NextRequest) {
  const { pathname } = request.nextUrl;

  if (!pathname.startsWith('/admin')) {
    return NextResponse.next();
  }

  const env = getSupabaseEnv();

  // Case 1: Supabase Cloud not yet configured
  if (!env) {
    const previewEnabled =
      isDevPreviewAllowed() && request.cookies.get(DEV_PREVIEW_COOKIE)?.value === '1';

    if (previewEnabled) {
      return NextResponse.next();
    }

    const loginUrl = new URL('/login', request.url);
    loginUrl.searchParams.set('reason', 'unconfigured');
    return NextResponse.redirect(loginUrl);
  }

  // Case 2: Enforce real Supabase Auth + RBAC role verification
  let response = NextResponse.next({ request });

  const supabase = createServerClient(env.url, env.anonKey, {
    cookies: {
      getAll() {
        return request.cookies.getAll();
      },
      setAll(cookiesToSet: CookieToSet[]) {
        cookiesToSet.forEach(({ name, value }) => request.cookies.set(name, value));
        response = NextResponse.next({ request });
        cookiesToSet.forEach(({ name, value, options }) =>
          response.cookies.set(name, value, options),
        );
      },
    },
  });

  const {
    data: { user },
  } = await supabase.auth.getUser();

  if (!user) {
    const loginUrl = new URL('/login', request.url);
    loginUrl.searchParams.set('next', pathname);
    return NextResponse.redirect(loginUrl);
  }

  const { data: roleRows } = await supabase
    .from('user_roles')
    .select('role')
    .eq('user_id', user.id);

  const hasAdminRole = (roleRows ?? []).some((row) =>
    ADMIN_PORTAL_ROLES.includes(row.role as PlazRole),
  );

  if (!hasAdminRole) {
    const loginUrl = new URL('/login', request.url);
    loginUrl.searchParams.set('reason', 'forbidden');
    return NextResponse.redirect(loginUrl);
  }

  return response;
}

export const config = {
  matcher: ['/admin/:path*'],
};
