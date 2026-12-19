import { createServerClient } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";
import {
  getSupabaseConfig,
  supabaseCookieOptions,
} from "@/lib/supabase/config";
import type { Database } from "@/types/database.types";

export async function proxy(request: NextRequest) {
  const { url, publishableKey } = getSupabaseConfig();
  const responseHeaders = new Headers({ "Cache-Control": "private, no-store" });
  let response = NextResponse.next({ request });
  responseHeaders.forEach((value, name) => response.headers.set(name, value));

  const supabase = createServerClient<Database>(url, publishableKey, {
    cookieOptions: supabaseCookieOptions,
    cookies: {
      getAll() {
        return request.cookies.getAll();
      },
      setAll(cookiesToSet, headers) {
        cookiesToSet.forEach(({ name, value }) => {
          request.cookies.set(name, value);
        });

        const previousCookies = response.cookies.getAll();
        Object.entries(headers).forEach(([name, value]) => {
          responseHeaders.set(name, value);
        });
        response = NextResponse.next({ request });
        responseHeaders.forEach((value, name) => {
          response.headers.set(name, value);
        });
        previousCookies.forEach((cookie) => response.cookies.set(cookie));
        cookiesToSet.forEach(({ name, value, options }) => {
          response.cookies.set(name, value, options);
        });
      },
    },
  });

  const { error } = await supabase.auth.getClaims();
  if (error && error.name !== "AuthSessionMissingError") {
    console.warn("Supabase session validation failed:", error.name);
  }

  return response;
}

export const config = {
  matcher: [
    "/((?!_next/static|_next/image|favicon.ico|.*\\.(?:svg|png|jpg|jpeg|gif|webp)$).*)",
  ],
};
