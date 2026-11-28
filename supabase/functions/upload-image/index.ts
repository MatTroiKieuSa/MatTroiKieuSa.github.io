import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { verifyTurnstile } from '../_shared/turnstile.ts';
import { corsHeaders } from '../_shared/cors.ts';

const MAX_SIZE = 5 * 1024 * 1024; // 5MB
const ALLOWED_TYPES = ['image/jpeg', 'image/png', 'image/webp'];

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { headers: corsHeaders });

  try {
    const formData = await req.formData();
    const file = formData.get('file') as File | null;
    const turnstileToken = formData.get('turnstile_token') as string | null;
    const bucket = (formData.get('bucket') as string) || 'user-uploads';

    if (!turnstileToken) return error('CAPTCHA required', 400);
    if (!file) return error('No file provided', 400);
    if (!ALLOWED_TYPES.includes(file.type)) return error('Chỉ hỗ trợ JPG, PNG, WebP', 400);
    if (file.size > MAX_SIZE) return error('Ảnh tối đa 5MB', 400);

    const ip = req.headers.get('x-forwarded-for')?.split(',')[0]?.trim() || 'unknown';
    const valid = await verifyTurnstile(turnstileToken, ip);
    if (!valid) return error('CAPTCHA không hợp lệ', 403);

    const supabase = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    );

    const ext = file.name.split('.').pop() || 'jpg';
    const path = `${Date.now()}-${Math.random().toString(36).slice(2)}.${ext}`;

    const { error: uploadError } = await supabase.storage
      .from(bucket)
      .upload(path, file, { contentType: file.type });

    if (uploadError) return error('Upload failed: ' + uploadError.message, 500);

    const { data: { publicUrl } } = supabase.storage.from(bucket).getPublicUrl(path);

    return new Response(JSON.stringify({ url: publicUrl }), {
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  } catch (e) {
    return error('Lỗi: ' + (e as Error).message, 500);
  }
});

function error(message: string, status: number) {
  return new Response(JSON.stringify({ error: message }), {
    status, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}
