-- ============================================================
--  서울소방 탁구 훈련일지 - 데이터베이스 설정 (대회 사이트 자료와 완전히 분리)
--  Supabase > SQL Editor 에 전체를 붙여넣고, 아래 두 곳의 코드만 바꾼 뒤 Run 하세요.
--  다시 실행해도 기존 훈련 기록은 지워지지 않고 코드만 새 값으로 바뀝니다.
-- ============================================================

create table if not exists tr_docs (
  kind text not null, id text not null,
  data jsonb not null default '{}', updated_at timestamptz not null default now(),
  primary key (kind, id)
);
create table if not exists tr_secret (role text primary key, hash text not null);

-- 표 직접 접근 전면 차단: 아래 함수(코드 확인)를 통해서만 읽고 쓸 수 있음
alter table tr_docs   enable row level security;
alter table tr_secret enable row level security;
revoke all on tr_docs, tr_secret from public, anon, authenticated;

do $$
declare
  team_code  text := '여기에_팀코드';        -- ★ 선수단 공용 코드 (6자 이상)
  admin_code text := '여기에_운영진코드';    -- ★ 운영진 코드 (8자 이상, 팀 코드와 다르게)
begin
  if team_code like '여기에%' or admin_code like '여기에%' then
    raise exception '팀 코드와 운영진 코드를 먼저 바꿔 주세요.'; end if;
  if length(team_code) < 6 or length(admin_code) < 8 or team_code = admin_code then
    raise exception '팀 코드 6자 이상, 운영진 코드 8자 이상, 서로 다르게 정해 주세요.'; end if;
  insert into tr_secret values
    ('member', encode(sha256(convert_to('tr:'||team_code ,'UTF8')),'hex')),
    ('admin',  encode(sha256(convert_to('tr:'||admin_code,'UTF8')),'hex'))
  on conflict (role) do update set hash = excluded.hash;
end $$;

create or replace function tr_role(p_code text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare r text;
begin
  select role into r from tr_secret
   where hash = encode(sha256(convert_to('tr:'||coalesce(p_code,''),'UTF8')),'hex');
  if r is null then perform pg_sleep(0.5); raise exception 'BAD_CODE'; end if;
  return r;
end $$;

create or replace function tr_load(p_code text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r text := tr_role(p_code);
begin
  return jsonb_build_object('role', r, 'docs', coalesce(
    (select jsonb_agg(jsonb_build_object('k',kind,'i',id,'d',data)) from tr_docs), '[]'::jsonb));
end $$;

-- 선수단 코드: 참석(att)·일지(log)·전적(match)만 / 운영진 코드: 전체
create or replace function tr_can(p_role text, p_kind text) returns boolean
language sql immutable as $$
  select case when p_role='admin' then p_kind in ('att','log','match','event','member','check','order','cfg')
              else p_kind in ('att','log','match') end $$;

create or replace function tr_save(p_code text, p_kind text, p_id text, p_data jsonb) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not tr_can(tr_role(p_code), p_kind) then raise exception 'NO_RIGHT'; end if;
  if length(p_id) not between 1 and 100 or length(p_data::text) > 20000 then raise exception 'TOO_BIG'; end if;
  insert into tr_docs(kind,id,data) values (p_kind,p_id,p_data)
  on conflict (kind,id) do update set data = excluded.data, updated_at = now();
end $$;

create or replace function tr_del(p_code text, p_kind text, p_id text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not tr_can(tr_role(p_code), p_kind) then raise exception 'NO_RIGHT'; end if;
  delete from tr_docs where kind = p_kind and id = p_id;
end $$;

revoke all on function tr_role(text), tr_can(text,text) from public, anon, authenticated;
revoke all on function tr_load(text), tr_save(text,text,text,jsonb), tr_del(text,text,text) from public;
grant execute on function tr_load(text), tr_save(text,text,text,jsonb), tr_del(text,text,text) to anon, authenticated;

-- 첫 실행 시 기본 자료 (이미 있으면 그대로 둠)
insert into tr_docs(kind,id,data) values
 ('cfg','main','{"title":"제9회 소방청장배 전국소방체전","date":"","end":"","place":"울주종합체육센터","addr":"울산 울주군 삼남읍 향교로 113","info":"실내 50면 · 주차 574면 · 수용 1,102명 · 예선·본선"}'),
 ('event','winner-20261219','{"type":"대회","title":"위너리그 토요일 개인전","date":"2026-12-19","time":"11:00","place":"힐링탁구클럽 (구로구 구로동 685-140)","memo":"1호선 구일역 도보 5분. 건물 앞·옆면 주차장 무료, 지정 구획 외 주차 시 견인 주의"}'),
 ('check','c1','{"t":"대회 일정·요강 확정 공문 확인","n":1}'),
 ('check','c2','{"t":"대표선수 선발 기준 확정","n":2}'),
 ('check','c3','{"t":"대표선수 선발 및 명단 확정","n":3}'),
 ('check','c4','{"t":"참가 신청서 제출","n":4}'),
 ('check','c5','{"t":"경기장 현지 확인(탁구대·바닥·조명)","n":5}'),
 ('check','c6','{"t":"출장·근무 조정 협의","n":6}'),
 ('check','c7','{"t":"숙소·차량 예약","n":7}'),
 ('check','c8','{"t":"경기복·용품 준비","n":8}'),
 ('check','c9','{"t":"선수단 보험 가입 확인","n":9}'),
 ('check','c10','{"t":"출전 순서 최종 확정","n":10}')
on conflict do nothing;

notify pgrst, 'reload schema';
