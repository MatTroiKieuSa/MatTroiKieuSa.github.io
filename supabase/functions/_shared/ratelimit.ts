import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

export async function checkRateLimit(key: string, maxPerWindow: number, windowMinutes: number): Promise<boolean> {
  const supabase = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  );

  const windowStart = new Date();
  windowStart.setMinutes(windowStart.getMinutes() - windowMinutes);

  const { data } = await supabase
    .from('rate_limits')
    .select('count')
    .eq('key', key)
    .gte('window_start', windowStart.toISOString());

  const total = (data || []).reduce((s: number, r: { count: number }) => s + r.count, 0);
  if (total >= maxPerWindow) return false;

  // Upsert current window
  const now = new Date();
  now.setSeconds(0, 0);
  await supabase.from('rate_limits').upsert(
    { key, window_start: now.toISOString(), count: 1 },
    { onConflict: 'key,window_start' }
  );

  return true;
}
