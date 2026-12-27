-- ChatLay: src/App.jsx-ийн ашигладаг бүх хүснэгт, RLS, storage, realtime.
-- Ажиллуулах: npx supabase db push

-- ===== PROFILES =====
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text unique not null,
  display_name text,
  avatar_url text,
  bio text,
  is_verified boolean default false,
  is_online boolean default false,
  last_seen timestamptz default now(),
  created_at timestamptz default now()
);

-- Шинэ хэрэглэгч бүртгүүлэхэд профайл автоматаар үүсгэнэ
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  base text := coalesce(nullif(split_part(new.email, '@', 1), ''), 'user');
begin
  -- ижил нэр байвал ард нь id-ийн эхийг залгана
  if exists (select 1 from public.profiles where username = base) then
    base := base || '_' || left(new.id::text, 8);
  end if;
  insert into public.profiles (id, username, display_name, avatar_url)
  values (
    new.id, base,
    coalesce(new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'name', base),
    coalesce(new.raw_user_meta_data->>'avatar_url', new.raw_user_meta_data->>'picture')
  );
  return new;
end $$;
revoke execute on function public.handle_new_user() from public;

create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- ===== COMMUNITIES, TOPICS =====
create table public.communities (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  slug text unique not null,
  description text,
  image_url text,
  creator_id uuid references public.profiles(id) on delete set null,
  created_at timestamptz default now()
);
create table public.community_members (
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.communities(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  joined_at timestamptz default now(),
  unique (community_id, user_id)
);
create table public.topics (
  id uuid primary key default gen_random_uuid(),
  name text unique not null,
  description text,
  icon text,
  post_count int default 0,
  follower_count int default 0,
  created_at timestamptz default now()
);
create table public.user_topics (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  topic_id uuid not null references public.topics(id) on delete cascade,
  unique (user_id, topic_id)
);

-- ===== POSTS =====
create table public.posts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  parent_id uuid references public.posts(id) on delete cascade,
  community_id uuid references public.communities(id) on delete set null,
  content text not null,
  image_url text,
  media_urls jsonb default '[]',
  tags text[],
  view_count int default 0,
  is_pinned boolean default false,
  scheduled_at timestamptz,
  edited_at timestamptz,
  created_at timestamptz default now()
);
create index on public.posts (created_at desc);
create index on public.posts (user_id);
create index on public.posts (parent_id);
create index on public.posts (community_id);

create table public.likes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  post_id uuid not null references public.posts(id) on delete cascade,
  created_at timestamptz default now(),
  unique (post_id, user_id)
);
create table public.reactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  post_id uuid not null references public.posts(id) on delete cascade,
  reaction_type text not null,
  created_at timestamptz default now(),
  unique (post_id, user_id)
);
create table public.reposts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  post_id uuid not null references public.posts(id) on delete cascade,
  created_at timestamptz default now(),
  unique (post_id, user_id)
);
create table public.bookmarks (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  post_id uuid not null references public.posts(id) on delete cascade,
  created_at timestamptz default now(),
  unique (user_id, post_id)
);
-- post_id-г UNIQUE болгож болохгүй: тэгвэл API polls-ийг массив биш объект болгож,
-- App.jsx-ийн post.polls[0] ажиллахгүй.
create table public.polls (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts(id) on delete cascade,
  question text not null,
  options jsonb not null default '[]',
  ends_at timestamptz,
  created_at timestamptz default now()
);
create index on public.polls (post_id);
create table public.poll_votes (
  id uuid primary key default gen_random_uuid(),
  poll_id uuid not null references public.polls(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  option_index int not null,
  unique (poll_id, user_id)
);
create table public.mentions (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts(id) on delete cascade,
  mentioned_user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz default now()
);
create table public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.profiles(id) on delete cascade,
  post_id uuid references public.posts(id) on delete cascade,
  reason text not null,
  status text default 'pending',
  created_at timestamptz default now()
);
create table public.tips (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references public.profiles(id) on delete cascade,
  receiver_id uuid not null references public.profiles(id) on delete cascade,
  post_id uuid references public.posts(id) on delete set null,
  amount numeric(10,2) not null check (amount > 0),
  created_at timestamptz default now()
);

-- ===== SOCIAL =====
create table public.follows (
  id uuid primary key default gen_random_uuid(),
  follower_id uuid not null references public.profiles(id) on delete cascade,
  following_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz default now(),
  unique (follower_id, following_id),
  check (follower_id <> following_id)
);
create index on public.follows (following_id);
create table public.blocked_users (
  id uuid primary key default gen_random_uuid(),
  blocker_id uuid not null references public.profiles(id) on delete cascade,
  blocked_id uuid not null references public.profiles(id) on delete cascade,
  unique (blocker_id, blocked_id)
);
create table public.activity (
  id uuid primary key default gen_random_uuid(),
  type text not null,
  user_id uuid not null constraint activity_user_id_fkey references public.profiles(id) on delete cascade,
  target_user_id uuid references public.profiles(id) on delete cascade,
  post_id uuid references public.posts(id) on delete cascade,
  is_read boolean default false,
  created_at timestamptz default now()
);
create index on public.activity (target_user_id, created_at desc);

-- ===== STORIES =====
create table public.stories (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  image_url text not null,
  caption text,
  created_at timestamptz default now(),
  expires_at timestamptz default (now() + interval '24 hours')
);
create table public.story_views (
  id uuid primary key default gen_random_uuid(),
  story_id uuid not null references public.stories(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  viewed_at timestamptz default now(),
  unique (story_id, user_id)
);

-- ===== MESSAGES =====
create table public.conversations (
  id uuid primary key default gen_random_uuid(),
  user1_id uuid not null references public.profiles(id) on delete cascade,
  user2_id uuid not null references public.profiles(id) on delete cascade,
  last_message_at timestamptz default now(),
  created_at timestamptz default now(),
  unique (user1_id, user2_id)
);
create table public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null constraint messages_sender_id_fkey references public.profiles(id) on delete cascade,
  receiver_id uuid not null references public.profiles(id) on delete cascade,
  content text not null,
  is_read boolean default false,
  created_at timestamptz default now()
);
create index on public.messages (conversation_id, created_at);

-- ===== PERSONAL =====
create table public.drafts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  content text,
  media_urls jsonb default '[]',
  tags text[],
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);
create table public.muted_keywords (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  keyword text not null,
  unique (user_id, keyword)
);
create table public.lists (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  name text not null,
  description text,
  created_at timestamptz default now()
);
create table public.list_members (
  id uuid primary key default gen_random_uuid(),
  list_id uuid not null references public.lists(id) on delete cascade,
  member_id uuid not null references public.profiles(id) on delete cascade,
  unique (list_id, member_id)
);

-- ===== ROW LEVEL SECURITY =====
grant usage on schema public to authenticated;
do $$
declare t text;
begin
  -- бүх хүснэгтэд RLS асааж, зөвхөн нэвтэрсэн хэрэглэгчид эрх өгнө
  for t in select tablename from pg_tables where schemaname = 'public' and tablename in (
    'profiles','communities','community_members','topics','user_topics','posts','likes','reactions',
    'reposts','bookmarks','polls','poll_votes','mentions','reports','tips','follows','blocked_users',
    'activity','stories','story_views','conversations','messages','drafts','muted_keywords','lists','list_members')
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;

  -- нэвтэрсэн бүх хүн уншина
  foreach t in array array['profiles','communities','community_members','topics','posts','likes',
    'reactions','reposts','polls','poll_votes','mentions','follows','stories'] loop
    execute format('create policy "read" on public.%I for select to authenticated using (true)', t);
  end loop;

  -- зөвхөн эзэн нь өөрчилнө (хувийн хүснэгтийг мөн зөвхөн эзэн нь уншина)
  foreach t in array array['community_members','user_topics','posts','likes','reactions','reposts',
    'bookmarks','poll_votes','stories','story_views','drafts','muted_keywords','lists'] loop
    execute format('create policy "own" on public.%I for all to authenticated
      using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id)', t);
  end loop;
end $$;

create policy "insert own" on public.profiles for insert to authenticated with check ((select auth.uid()) = id);
create policy "update own" on public.profiles for update to authenticated
  using ((select auth.uid()) = id) with check ((select auth.uid()) = id);
-- "баталгаажсан" тэмдгийг хэрэглэгч өөртөө өгч чадахгүй
revoke insert, update on public.profiles from authenticated;
grant insert (id, username, display_name, avatar_url, bio),
      update (id, username, display_name, avatar_url, bio, is_online, last_seen)
  on public.profiles to authenticated;

create policy "own" on public.communities for all to authenticated
  using ((select auth.uid()) = creator_id) with check ((select auth.uid()) = creator_id);
create policy "own" on public.follows for all to authenticated
  using ((select auth.uid()) = follower_id) with check ((select auth.uid()) = follower_id);
create policy "own" on public.blocked_users for all to authenticated
  using ((select auth.uid()) = blocker_id) with check ((select auth.uid()) = blocker_id);

create policy "post owner" on public.polls for insert to authenticated with check (
  exists (select 1 from public.posts p where p.id = post_id and p.user_id = (select auth.uid())));
create policy "post owner" on public.mentions for insert to authenticated with check (
  exists (select 1 from public.posts p where p.id = post_id and p.user_id = (select auth.uid())));

create policy "send" on public.reports for insert to authenticated with check ((select auth.uid()) = reporter_id);
create policy "send" on public.tips for insert to authenticated with check ((select auth.uid()) = sender_id);
create policy "read own" on public.tips for select to authenticated
  using ((select auth.uid()) in (sender_id, receiver_id));

create policy "create" on public.activity for insert to authenticated with check ((select auth.uid()) = user_id);
create policy "read mine" on public.activity for select to authenticated using ((select auth.uid()) = target_user_id);
create policy "mark read" on public.activity for update to authenticated
  using ((select auth.uid()) = target_user_id) with check ((select auth.uid()) = target_user_id);

create policy "participants" on public.conversations for all to authenticated
  using ((select auth.uid()) in (user1_id, user2_id)) with check ((select auth.uid()) in (user1_id, user2_id));
create policy "read" on public.messages for select to authenticated
  using ((select auth.uid()) in (sender_id, receiver_id));
create policy "send" on public.messages for insert to authenticated with check (
  (select auth.uid()) = sender_id and exists (
    select 1 from public.conversations c where c.id = conversation_id
      and sender_id in (c.user1_id, c.user2_id) and receiver_id in (c.user1_id, c.user2_id)));

create policy "list owner" on public.list_members for all to authenticated
  using (exists (select 1 from public.lists l where l.id = list_id and l.user_id = (select auth.uid())))
  with check (exists (select 1 from public.lists l where l.id = list_id and l.user_id = (select auth.uid())));

-- ===== STORAGE (зураг, видео) =====
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('post-images', 'post-images', true, 52428800, array['image/*','video/*']),
  ('stories', 'stories', true, 10485760, array['image/*'])
on conflict (id) do nothing;
create policy "chatlay upload" on storage.objects for insert to authenticated
  with check (bucket_id in ('post-images', 'stories'));

-- ===== REALTIME =====
alter publication supabase_realtime add table public.posts, public.messages;

-- ===== ЖИШЭЭ ӨГӨГДӨЛ =====
insert into public.communities (name, slug, description, image_url) values
  ('Mongol Coder', 'mongol-coder', 'Mongolian programmers community', 'https://api.dicebear.com/7.x/identicon/svg?seed=mongol-coder'),
  ('Tech Mongol', 'tech-mongol', 'Technology news and discussions', 'https://api.dicebear.com/7.x/identicon/svg?seed=tech-mongol'),
  ('Startup UB', 'startup-ub', 'Ulaanbaatar startup ecosystem', 'https://api.dicebear.com/7.x/identicon/svg?seed=startup-ub');
insert into public.topics (name) values
  ('Technology'),('Sports'),('Music'),('Gaming'),('News'),('Art'),('Food'),('Travel'),
  ('Science'),('Movies'),('Books'),('Fitness'),('Business');
