import type { Env } from './types';
import { handleChallenge } from './routes/challenge';
import { handleWalletVerify, handleWalletList, handleWalletRemove } from './routes/wallets';
import { handleInviteClaim } from './routes/invites';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type',
};

const withCors = (res: Response) => {
  const r = new Response(res.body, res);
  for (const [k, v] of Object.entries(CORS)) r.headers.set(k, v);
  return r;
};

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: CORS });

    const { pathname } = new URL(request.url);
    let res: Response;

    try {
      if (request.method !== 'POST') {
        res = Response.json({ error: 'Method not allowed' }, { status: 405 });
      } else if (pathname === '/auth/challenge') {
        res = await handleChallenge(request, env);
      } else if (pathname === '/wallets/verify') {
        res = await handleWalletVerify(request, env);
      } else if (pathname === '/wallets/list') {
        res = await handleWalletList(request, env);
      } else if (pathname === '/wallets/remove') {
        res = await handleWalletRemove(request, env);
      } else if (pathname === '/invites/claim') {
        res = await handleInviteClaim(request, env);
      } else {
        res = Response.json({ error: 'Not found' }, { status: 404 });
      }
    } catch (e: any) {
      console.error(e);
      res = Response.json({ error: 'Internal server error' }, { status: 500 });
    }

    return withCors(res);
  },
} satisfies ExportedHandler<Env>;
