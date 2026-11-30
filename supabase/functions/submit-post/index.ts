import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { verifyTurnstile } from '../_shared/turnstile.ts';
import { checkRateLimit } from '../_shared/ratelimit.ts';
import { corsHeaders } from '../_shared/cors.ts';

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { headers: corsHeaders });

  try {
    const body = await req.json();
    const { turnstile_token, display_name, title, content, images, fingerprint } = body;

    if (!turnstile_token) return error('Vui lòng hoàn thành CAPTCHA', 400);
    if (!title || title.length < 3) return error('Tiêu đề tối thiểu 3 ký tự', 400);
    if (title.length > 200) return error('Tiêu đề tối đa 200 ký tự', 400);
    if (!content || content.length < 10) return error('Nội dung tối thiểu 10 ký tự', 400);
    if (content.length > 5000) return error('Nội dung tối đa 5000 ký tự', 400);
    if (images && images.length > 5) return error('Tối đa 5 ảnh', 400);

    const ip = req.headers.get('x-forwarded-for')?.split(',')[0]?.trim() || 'unknown';
    const captcha = await verifyTurnstile(turnstile_token);
    if (!captcha.success) {
      const detail = captcha.codes.length ? ` (${captcha.codes.join(', ')})` : '';
      return error('CAPTCHA không hợp lệ' + detail, 403);
    }

    const ipHash = await hashString(ip);
    const allowed = await checkRateLimit(`post:${ipHash}`, 5, 1440);
    if (!allowed) return error('Bạn đã đăng quá nhiều bài hôm nay.', 429);

    const supabase = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    );

    const { data, error: dbError } = await supabase.from('community_posts').insert({
      display_name: (display_name || 'Khách').slice(0, 50).replace(/<[^>]*>/g, ''),
      title: title.slice(0, 200).replace(/<[^>]*>/g, ''),
      content: content.slice(0, 5000).replace(/<[^>]*>/g, ''),
      images: (images || []).slice(0, 5).filter((u: string) => typeof u === 'string' && u.startsWith('http')),
      fingerprint: fingerprint || null,
      ip_hash: ipHash,
      status: 'pending',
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
