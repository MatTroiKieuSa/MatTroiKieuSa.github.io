export interface TurnstileResult {
  success: boolean;
  codes: string[];
}

export async function verifyTurnstile(token: string): Promise<TurnstileResult> {
  const secret = Deno.env.get('TURNSTILE_SECRET_KEY');
  if (!secret) throw new Error('TURNSTILE_SECRET_KEY not configured');

  const res = await fetch('https://challenges.cloudflare.com/turnstile/v0/siteverify', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ secret, response: token }),
  });
  const data = await res.json();
  return {
    success: data.success === true,
    codes: Array.isArray(data['error-codes']) ? data['error-codes'] : [],
  };
}
