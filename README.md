This is a [Next.js](https://nextjs.org) project bootstrapped with [`create-next-app`](https://nextjs.org/docs/app/api-reference/cli/create-next-app).

## Getting Started

First, run the development server:

```bash
npm run dev
# or
yarn dev
# or
pnpm dev
# or
bun dev
```

Open [http://localhost:3000](http://localhost:3000) with your browser to see the result.

## Customer applications

The Advertise With Us form requires migration 009 and creates pending applications. City is free text because the reference city list is not exhaustive.

The submission RPC enforces a shared limit of 30 accepted applications per 10 minutes and 100 per 24 hours, as well as one pending application per normalized email. These limits bound stored submissions but can be exhausted by an attacker; they are not per-client rate limits or email verification. Before public deployment, protect both the application endpoint and the directly reachable Supabase submission RPC with trusted-edge abuse controls. Do not rely on client-supplied forwarding headers.

## Application review and invitations

Migration 010 adds `/admin/login` and `/admin/applications`. Administrators need an active administrator profile and a previously enrolled TOTP factor; reviews require MFA and a reason. Configure `SUPABASE_SERVICE_ROLE_KEY` and `PUBLIC_URL` as server-only environment variables, configure Auth email delivery, and allow the `/activate` redirect in Supabase Auth. Never expose the service-role key to the browser. The application refuses to send invitations unless public and anonymous Auth signup are disabled in the running Auth service; updating the local configuration alone does not change an already running service.

## Customer activation and agreements

Migration 011 enables `/activate` and `/admin/agreements`. An active administrator with an enrolled MFA factor can publish separately versioned Customer Agreement, Terms of Service, and Privacy Policy text. Only publish approved text; published versions cannot be edited. Activation is blocked until all three current documents are published.

An invited customer must verify the invitation, set and confirm a password, and explicitly accept the current documents. The database checks the invitation's approved application and verified Auth identity, requires a password change and current document IDs, and atomically creates the customer profile and versioned acceptance records. Existing customer profiles are not changed. Document acceptance is separate from any recurring billing consent.

If an invitation has expired or been consumed, request a recovery email on `/activate` and open the link in the same browser that requested it. Auth email delivery, rate limits, and the `/activate` redirect allow-list must be configured. Cross-origin Auth deployments must expose `X-Supabase-Api-Version` so the SDK can identify Auth errors. Public and anonymous Auth signup must remain disabled in the running service.

An explicit pre-delivery email rate-limit failure may be retried if no Auth account exists. Sending or uncertain outcomes cannot be retried through the application because delivery and completion may be ambiguous; investigate them with the Auth and email operators. Do not manually reset an invitation while its original request might still execute.

## Customer dashboard

The customer dashboard requires migration 012. Apply it before enabling the dashboard; the application fails closed if its security RPC is unavailable. Active existing customers remain eligible, while invited customers must first complete activation. Private customer data and operations require an active customer profile and, when a verified MFA factor exists, an `aal2` session. Public records remain public.

Customers can sign in at `/customer/login`, set up a TOTP authenticator in Profile and Security, and request a password recovery link at `/customer/recover`. Configure Auth email delivery, rate limits, and the `/customer/recover` redirect allow-list. Recovery uses PKCE: request and open the link in the same browser. Other enrolled factor types are not supported by this interface. The overview shows up to 50 recent records per list; content and billing management remain separate workflows.

You can start editing the page by modifying `app/page.tsx`. The page auto-updates as you edit the file.

This project uses [`next/font`](https://nextjs.org/docs/app/building-your-application/optimizing/fonts) to automatically optimize and load [Geist](https://vercel.com/font), a new font family for Vercel.

## Learn More

To learn more about Next.js, take a look at the following resources:

- [Next.js Documentation](https://nextjs.org/docs) - learn about Next.js features and API.
- [Learn Next.js](https://nextjs.org/learn) - an interactive Next.js tutorial.

You can check out [the Next.js GitHub repository](https://github.com/vercel/next.js) - your feedback and contributions are welcome!

## Deploy on Vercel

The easiest way to deploy your Next.js app is to use the [Vercel Platform](https://vercel.com/new?utm_medium=default-template&filter=next.js&utm_source=create-next-app&utm_campaign=create-next-app-readme) from the creators of Next.js.

Check out our [Next.js deployment documentation](https://nextjs.org/docs/app/building-your-application/deploying) for more details.
