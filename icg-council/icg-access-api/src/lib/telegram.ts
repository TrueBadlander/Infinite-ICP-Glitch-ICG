const TG = 'https://api.telegram.org';

// single-use link, 15 min window — user clicks and joins directly, no /start needed
export async function createInviteLink(botToken: string, chatId: string): Promise<string> {
  const expireDate = Math.floor(Date.now() / 1000) + 15 * 60;

  const res = await fetch(`${TG}/bot${botToken}/createChatInviteLink`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ chat_id: chatId, member_limit: 1, expire_date: expireDate }),
  });

  const data = await res.json() as { ok: boolean; description?: string; result?: { invite_link: string } };
  if (!data.ok || !data.result) throw new Error(data.description ?? 'unknown Telegram error');

  return data.result.invite_link;
}
