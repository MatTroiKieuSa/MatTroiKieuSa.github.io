import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { verifyTurnstile } from '../_shared/turnstile.ts';
import { checkRateLimit } from '../_shared/ratelimit.ts';
import { corsHeaders } from '../_shared/cors.ts';

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { headers: corsHeaders });

  try {
    const body = await req.json();
    const { turnstile_token, post_id, display_name, content, fingerprint } = body;

    if (!turnstile_token) return error('Vui lòng hoàn thành CAPTCHA', 400);
    if (!post_id) return error('post_id required', 400);
    if (!content || content.length < 2) return error('Bình luận tối thiểu 2 ký tự', 400);
    if (content.length > 1000) return error('Bình luận tối đa 1000 ký tự', 400);

    const ip = req.headers.get('x-forwarded-for')?.split(',')[0]?.trim() || 'unknown';
    const captcha = await verifyTurnstile(turnstile_token);
    if (!captcha.success) {
      const detail = captcha.codes.length ? ` (${captcha.codes.join(', ')})` : '';
      return error('CAPTCHA không hợp lệ' + detail, 403);
    }

    const ipHash = await hashString(ip);
    const allowed = await checkRateLimit(`comment:${ipHash}`, 20, 1440);
    if (!allowed) return error('Bạn đã bình luận quá nhiều hôm nay.', 429);

    const supabase = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    );

    const { data, error: dbError } = await supabase.from('community_comments').insert({
      post_id,
      display_name: (display_name || 'Khách').slice(0, 50).replace(/<[^>]*>/g, ''),
      content: content.slice(0, 1000).replace(/<[^>]*>/g, ''),
      fingerprint: fingerprint || null,
      status: 'published',
    }).select('id').single();

    if (dbError) return error('Lỗi: ' + dbError.message, 500);

    return new Response(JSON.stringify({ success: true, id: data.id }), {
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  } catch (e) {
    return error('Lỗi server: ' + (e as Error).message, 500);
  }
});

function error(message: string, status: number) {
  return new Response(JSON.stringify({ error: message }), {
    status, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

async function hashString(s: string): Promise<string> {
  const data = new TextEncoder().encode(s);
  const hash = await crypto.subtle.digest('SHA-256', data);
  return Array.from(new Uint8Array(hash)).map(b => b.toString(16).padStart(2, '0')).join('').slice(0, 16);
}
