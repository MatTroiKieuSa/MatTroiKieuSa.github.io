import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { verifyTurnstile } from '../_shared/turnstile.ts';
import { checkRateLimit } from '../_shared/ratelimit.ts';
import { corsHeaders } from '../_shared/cors.ts';

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { headers: corsHeaders });

  try {
    const body = await req.json();
    const { turnstile_token, display_name, rating, title, content, images, fingerprint } = body;

    // Validate required fields
    if (!turnstile_token) return error('Vui lòng hoàn thành CAPTCHA', 400);
    if (!rating || rating < 1 || rating > 5) return error('Rating phải từ 1-5', 400);
    if (typeof content !== 'string' || !content.trim()) return error('Vui lòng nhập nội dung đánh giá', 400);
    if (content.length > 2000) return error('Nội dung tối đa 2000 ký tự', 400);
    if (title && title.length > 100) return error('Tiêu đề tối đa 100 ký tự', 400);
    if (images && images.length > 3) return error('Tối đa 3 ảnh', 400);

    // Verify Turnstile
    const ip = req.headers.get('x-forwarded-for')?.split(',')[0]?.trim() || 'unknown';
    const captcha = await verifyTurnstile(turnstile_token);
    if (!captcha.success) {
      const detail = captcha.codes.length ? ` (${captcha.codes.join(', ')})` : '';
      return error('CAPTCHA không hợp lệ' + detail, 403);
    }

    // Rate limit: 3 reviews per IP per day
    const ipHash = await hashString(ip);
    const allowed = await checkRateLimit(`review:${ipHash}`, 3, 1440);
    if (!allowed) return error('Bạn đã gửi quá nhiều đánh giá hôm nay. Vui lòng thử lại sau.', 429);

    // Sanitize
    const cleanName = (display_name || 'Khách hàng').slice(0, 50).replace(/<[^>]*>/g, '');
    const cleanContent = content.slice(0, 2000).replace(/<[^>]*>/g, '');
    const cleanTitle = title ? title.slice(0, 100).replace(/<[^>]*>/g, '') : null;
    const cleanImages = (images || []).slice(0, 3).filter((u: string) => typeof u === 'string' && u.startsWith('http'));

    // Insert with service_role
    const supabase = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    );

    const { data, error: dbError } = await supabase.from('shop_reviews').insert({
      display_name: cleanName,
      rating: Math.round(rating),
      title: cleanTitle,
      content: cleanContent,
      images: cleanImages,
      fingerprint: fingerprint || null,
      ip_hash: ipHash,
      status: 'pending',
    }).select('id').single();

    if (dbError) return error('Lỗi lưu đánh giá: ' + dbError.message, 500);

    return new Response(JSON.stringify({ success: true, id: data.id }), {
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  } catch (e) {
    return error('Lỗi server: ' + (e as Error).message, 500);
  }
});

function error(message: string, status: number) {
  return new Response(JSON.stringify({ error: message }), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

async function hashString(s: string): Promise<string> {
  const data = new TextEncoder().encode(s);
  const hash = await crypto.subtle.digest('SHA-256', data);
  return Array.from(new Uint8Array(hash)).map(b => b.toString(16).padStart(2, '0')).join('').slice(0, 16);
}
