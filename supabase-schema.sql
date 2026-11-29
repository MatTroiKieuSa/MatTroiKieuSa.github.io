-- ============================================================
-- Mặt Trời Kiêu Sa — Full Database Schema
-- Run this in Supabase SQL Editor (Dashboard > SQL Editor)
-- Safe to re-run: uses IF NOT EXISTS and DROP IF EXISTS
-- ============================================================

-- Drop existing policies to avoid conflicts on re-run
do $$
declare
  r record;
begin
  for r in (
    select policyname, tablename, schemaname
    from pg_policies
    where schemaname = 'public'
  ) loop
    execute format('drop policy if exists %I on %I.%I', r.policyname, r.schemaname, r.tablename);
  end loop;
end $$;

-- ════════════════════════════════════════════════════════════
-- 1. ADMIN PROFILES
-- ════════════════════════════════════════════════════════════

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text,
  avatar_url text,
  is_admin boolean not null default false,
  created_at timestamptz default now()
);

alter table public.profiles enable row level security;

create policy "Anyone can read profiles" on public.profiles
  for select using (true);
create policy "Users can insert own profile" on public.profiles
  for insert with check (auth.uid() = id);
create policy "Users can update own profile" on public.profiles
  for update using (auth.uid() = id);

-- Auto-create profile on signup
create or replace function public.handle_new_user()
returns trigger as $$
begin
  insert into public.profiles (id, display_name, avatar_url)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'name', split_part(new.email, '@', 1)),
    new.raw_user_meta_data->>'avatar_url'
  );
  return new;
end;
$$ language plpgsql security definer;

create or replace trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Helper: check if current user is admin
create or replace function public.is_admin()
returns boolean as $$
  select exists(select 1 from public.profiles where id = auth.uid() and is_admin = true);
$$ language sql security definer stable;

-- ════════════════════════════════════════════════════════════
-- 2. CATEGORIES
-- ════════════════════════════════════════════════════════════

create table if not exists public.categories (
  id uuid default gen_random_uuid() primary key,
  handle text unique not null,
  title text not null,
  description text default '',
  image_url text,
  sort_order int default 0,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

alter table public.categories enable row level security;

create policy "Anyone can read categories" on public.categories
  for select using (true);
create policy "Admin can insert categories" on public.categories
  for insert with check (public.is_admin());
create policy "Admin can update categories" on public.categories
  for update using (public.is_admin());
create policy "Admin can delete categories" on public.categories
  for delete using (public.is_admin());

-- ════════════════════════════════════════════════════════════
-- 3. PRODUCTS
-- ════════════════════════════════════════════════════════════

create table if not exists public.products (
  id uuid default gen_random_uuid() primary key,
  handle text unique not null,
  title text not null,
  description text default '',
  price numeric not null default 0,
  compare_at_price numeric,
  currency text not null default 'VND',
  category_handles text[] default '{}',
  tags text[] default '{}',
  images jsonb default '[]',
  variants jsonb default '[]',
  stock_quantity int default 0,
  condition text not null default 'new' check (condition in ('new', 'like_new', 'display', 'used')),
  is_featured boolean default false,
  is_bestseller boolean default false,
  status text not null default 'draft' check (status in ('draft', 'published', 'archived')),
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

create index if not exists idx_products_status on public.products(status);
create index if not exists idx_products_handle on public.products(handle);

alter table public.products enable row level security;

create policy "Anyone can read published products" on public.products
  for select using (status = 'published');
create policy "Admin can read all products" on public.products
  for select using (public.is_admin());
create policy "Admin can insert products" on public.products
  for insert with check (public.is_admin());
create policy "Admin can update products" on public.products
  for update using (public.is_admin());
create policy "Admin can delete products" on public.products
  for delete using (public.is_admin());

-- ════════════════════════════════════════════════════════════
-- 4. STORE CONTENT (key-value for homepage sections)
-- ════════════════════════════════════════════════════════════

create table if not exists public.store_content (
  key text primary key,
  value jsonb not null default '{}',
  updated_at timestamptz default now()
);

alter table public.store_content enable row level security;

create policy "Anyone can read store content" on public.store_content
  for select using (true);
create policy "Admin can update store content" on public.store_content
  for update using (public.is_admin());
create policy "Admin can insert store content" on public.store_content
  for insert with check (public.is_admin());

-- Default store content
insert into public.store_content (key, value) values
  ('announcement', '{"text": "✨Voucher free ship · 💝 Giảm 3% đơn đầu tiên", "enabled": true}'::jsonb),
  ('hero', '{"title": "Tiệm của Mặt Trời Kiêu Sa 🎀", "subtitle": "Mỹ phẩm chính hãng, skincare, makeup và chăm sóc cá nhân. Giao hàng toàn quốc, đổi trả dễ dàng 💕", "cta_text": "Khám phá ngay →", "cta_link": "/collections/apparel", "badge": "✨ Miễn phí ship từ 99K", "promo_discount": "Giảm 5%"}'::jsonb),
  ('benefits', '[{"img": "/stickers/01-giao-hang-nhanh.png", "label": "Giao hàng nhanh chóng"}, {"img": "/stickers/02-thanh-toan-an-toan.png", "label": "Thanh toán an toàn"}, {"img": "/stickers/03-qua-tang-xinh-xan.png", "label": "Quà tặng xinh xắn"}, {"img": "/stickers/04-ho-tro-khach-hang.png", "label": "Hỗ trợ 24/7"}, {"img": "/stickers/05-doi-tra-linh-hoat.png", "label": "Đổi trả linh hoạt"}]'::jsonb),
  ('footer', '{"about": "Cửa hàng mỹ phẩm chính hãng, chăm sóc sắc đẹp cho bạn gái. Giao hàng toàn quốc 💕"}'::jsonb);

-- ════════════════════════════════════════════════════════════
-- 5. SHOP REVIEWS (anonymous — no user_id required)
-- ════════════════════════════════════════════════════════════

create table if not exists public.shop_reviews (
  id uuid default gen_random_uuid() primary key,
  display_name text not null default 'Khách hàng',
  rating smallint not null check (rating >= 1 and rating <= 5),
  title text,
  content text not null check (char_length(content) >= 10),
  images text[] default '{}',
  status text not null default 'pending' check (status in ('pending', 'published', 'rejected', 'hidden')),
  helpful_count int not null default 0,
  fingerprint text,
  ip_hash text,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

create index if not exists idx_shop_reviews_status on public.shop_reviews(status, created_at desc);

alter table public.shop_reviews enable row level security;

-- Public: read published reviews only
create policy "Anyone can read published shop reviews" on public.shop_reviews
  for select using (status = 'published');
-- INSERT is handled via Edge Function (not direct client insert)
-- Admin: full access
create policy "Admin can read all shop reviews" on public.shop_reviews
  for select using (public.is_admin());
create policy "Admin can update shop reviews" on public.shop_reviews
  for update using (public.is_admin());
create policy "Admin can delete shop reviews" on public.shop_reviews
  for delete using (public.is_admin());

-- ════════════════════════════════════════════════════════════
-- 6. SHOP REVIEW REPLIES (admin only)
-- ════════════════════════════════════════════════════════════

create table if not exists public.shop_review_replies (
  id uuid default gen_random_uuid() primary key,
  review_id uuid not null references public.shop_reviews(id) on delete cascade,
  admin_id uuid not null references auth.users(id),
  content text not null,
  created_at timestamptz default now()
);

alter table public.shop_review_replies enable row level security;

create policy "Anyone can read review replies" on public.shop_review_replies
  for select using (true);
create policy "Admin can insert review replies" on public.shop_review_replies
  for insert with check (public.is_admin());
create policy "Admin can update review replies" on public.shop_review_replies
  for update using (public.is_admin());
create policy "Admin can delete review replies" on public.shop_review_replies
  for delete using (public.is_admin());

-- ════════════════════════════════════════════════════════════
-- 7. SHOP REVIEW HELPFUL VOTES (anonymous, fingerprint-based)
-- ════════════════════════════════════════════════════════════

create table if not exists public.shop_review_helpful (
  id uuid default gen_random_uuid() primary key,
  review_id uuid not null references public.shop_reviews(id) on delete cascade,
  fingerprint text not null,
  created_at timestamptz default now(),
  unique(review_id, fingerprint)
);

alter table public.shop_review_helpful enable row level security;

create policy "Anyone can read helpful votes" on public.shop_review_helpful
  for select using (true);
-- INSERT via anon: allowed (fingerprint deduplicated)
create policy "Anyone can vote helpful" on public.shop_review_helpful
  for insert with check (true);

-- Auto-update helpful_count
create or replace function public.update_shop_review_helpful_count()
returns trigger as $$
begin
  if TG_OP = 'INSERT' then
    update public.shop_reviews set helpful_count = helpful_count + 1 where id = NEW.review_id;
  elsif TG_OP = 'DELETE' then
    update public.shop_reviews set helpful_count = helpful_count - 1 where id = OLD.review_id;
  end if;
  return null;
end;
$$ language plpgsql security definer;

create trigger on_shop_review_helpful_change
  after insert or delete on public.shop_review_helpful
  for each row execute function public.update_shop_review_helpful_count();

-- ════════════════════════════════════════════════════════════
-- 8. COMMUNITY POSTS (anonymous)
-- ════════════════════════════════════════════════════════════

create table if not exists public.community_posts (
  id uuid default gen_random_uuid() primary key,
  display_name text not null default 'Khách',
  title text not null check (char_length(title) >= 3),
  content text not null check (char_length(content) >= 10),
  images text[] default '{}',
  status text not null default 'pending' check (status in ('pending', 'published', 'hidden')),
  like_count int not null default 0,
  comment_count int not null default 0,
  fingerprint text,
  ip_hash text,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

create index if not exists idx_community_posts_status on public.community_posts(status, created_at desc);

alter table public.community_posts enable row level security;

create policy "Anyone can read published posts" on public.community_posts
  for select using (status = 'published');
-- INSERT via Edge Function
create policy "Admin can read all posts" on public.community_posts
  for select using (public.is_admin());
create policy "Admin can update posts" on public.community_posts
  for update using (public.is_admin());
create policy "Admin can delete posts" on public.community_posts
  for delete using (public.is_admin());

-- ════════════════════════════════════════════════════════════
-- 9. COMMUNITY COMMENTS (anonymous)
-- ════════════════════════════════════════════════════════════

create table if not exists public.community_comments (
  id uuid default gen_random_uuid() primary key,
  post_id uuid not null references public.community_posts(id) on delete cascade,
  display_name text not null default 'Khách',
  content text not null check (char_length(content) >= 2),
  like_count int not null default 0,
  fingerprint text,
  status text not null default 'published' check (status in ('published', 'hidden')),
  created_at timestamptz default now()
);

create index if not exists idx_community_comments_post on public.community_comments(post_id, created_at);

alter table public.community_comments enable row level security;

create policy "Anyone can read published comments" on public.community_comments
  for select using (status = 'published');
-- INSERT via Edge Function
create policy "Admin can read all comments" on public.community_comments
  for select using (public.is_admin());
create policy "Admin can update comments" on public.community_comments
  for update using (public.is_admin());
create policy "Admin can delete comments" on public.community_comments
  for delete using (public.is_admin());

-- Auto-update comment_count
create or replace function public.update_comment_count()
returns trigger as $$
begin
  if TG_OP = 'INSERT' then
    update public.community_posts set comment_count = comment_count + 1 where id = NEW.post_id;
  elsif TG_OP = 'DELETE' then
    update public.community_posts set comment_count = comment_count - 1 where id = OLD.post_id;
  end if;
  return null;
end;
$$ language plpgsql security definer;

create trigger on_community_comment_change
  after insert or delete on public.community_comments
  for each row execute function public.update_comment_count();

-- ════════════════════════════════════════════════════════════
-- 10. COMMUNITY LIKES (anonymous, fingerprint-based)
-- ════════════════════════════════════════════════════════════

create table if not exists public.community_likes (
  id uuid default gen_random_uuid() primary key,
  target_type text not null check (target_type in ('post', 'comment')),
  target_id uuid not null,
  fingerprint text not null,
  created_at timestamptz default now(),
  unique(target_type, target_id, fingerprint)
);

alter table public.community_likes enable row level security;

create policy "Anyone can read likes" on public.community_likes
  for select using (true);
create policy "Anyone can insert likes" on public.community_likes
  for insert with check (true);

-- Auto-update like_count on posts/comments
create or replace function public.update_like_count()
returns trigger as $$
begin
  if TG_OP = 'INSERT' then
    if NEW.target_type = 'post' then
      update public.community_posts set like_count = like_count + 1 where id = NEW.target_id;
    elsif NEW.target_type = 'comment' then
      update public.community_comments set like_count = like_count + 1 where id = NEW.target_id;
    end if;
  elsif TG_OP = 'DELETE' then
    if OLD.target_type = 'post' then
      update public.community_posts set like_count = like_count - 1 where id = OLD.target_id;
    elsif OLD.target_type = 'comment' then
      update public.community_comments set like_count = like_count - 1 where id = OLD.target_id;
    end if;
  end if;
  return null;
end;
$$ language plpgsql security definer;

create trigger on_community_like_change
  after insert or delete on public.community_likes
  for each row execute function public.update_like_count();

-- ════════════════════════════════════════════════════════════
-- 11. COMMUNITY REPORTS (anonymous)
-- ════════════════════════════════════════════════════════════

create table if not exists public.community_reports (
  id uuid default gen_random_uuid() primary key,
  target_type text not null check (target_type in ('post', 'comment', 'review')),
  target_id uuid not null,
  reason text not null,
  fingerprint text,
  status text not null default 'pending' check (status in ('pending', 'reviewed', 'dismissed')),
  created_at timestamptz default now()
);

alter table public.community_reports enable row level security;

create policy "Anyone can submit reports" on public.community_reports
  for insert with check (true);
create policy "Admin can read reports" on public.community_reports
  for select using (public.is_admin());
create policy "Admin can update reports" on public.community_reports
  for update using (public.is_admin());

-- ════════════════════════════════════════════════════════════
-- 12. STORAGE BUCKETS
-- ════════════════════════════════════════════════════════════

-- Product images (admin only upload)
insert into storage.buckets (id, name, public) values ('product-images', 'product-images', true)
  on conflict (id) do nothing;

create policy "Anyone can view product images" on storage.objects
  for select using (bucket_id = 'product-images');
create policy "Admin can upload product images" on storage.objects
  for insert with check (bucket_id = 'product-images' and exists(select 1 from public.profiles where id = auth.uid() and is_admin = true));
create policy "Admin can delete product images" on storage.objects
  for delete using (bucket_id = 'product-images' and exists(select 1 from public.profiles where id = auth.uid() and is_admin = true));

-- Review/community images (uploaded via Edge Function)
insert into storage.buckets (id, name, public) values ('user-uploads', 'user-uploads', true)
  on conflict (id) do nothing;

create policy "Anyone can view user uploads" on storage.objects
  for select using (bucket_id = 'user-uploads');
-- Upload is done server-side via Edge Function using service_role key

-- Store content images (admin only)
insert into storage.buckets (id, name, public) values ('store-content', 'store-content', true)
  on conflict (id) do nothing;

create policy "Anyone can view store content images" on storage.objects
  for select using (bucket_id = 'store-content');
create policy "Admin can upload store content images" on storage.objects
  for insert with check (bucket_id = 'store-content' and exists(select 1 from public.profiles where id = auth.uid() and is_admin = true));
create policy "Admin can delete store content images" on storage.objects
  for delete using (bucket_id = 'store-content' and exists(select 1 from public.profiles where id = auth.uid() and is_admin = true));

-- ════════════════════════════════════════════════════════════
-- 13. RATE LIMITING TABLE (for Edge Functions)
-- ════════════════════════════════════════════════════════════

create table if not exists public.rate_limits (
  key text not null,
  window_start timestamptz not null,
  count int not null default 1,
  primary key (key, window_start)
);

alter table public.rate_limits enable row level security;
-- No public access — only used by Edge Functions with service_role

-- Cleanup old rate limit entries (run periodically or via pg_cron)
create or replace function public.cleanup_rate_limits()
returns void as $$
  delete from public.rate_limits where window_start < now() - interval '1 day';
$$ language sql security definer;
