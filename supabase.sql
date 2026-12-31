-- «تقمّصها» — نسخة خارجية مستقلة
-- الصق هذا الملف كاملًا في Supabase ← SQL Editor ← Run (مرة واحدة، وقابل لإعادة التشغيل)
-- الجداول مسبوقة بـ taq_ حتى لا تتعارض مع جداول المخبأ/الشاطح/بينا غريب في مشروع mukhabba.
-- الأمان: لا وصول مباشر للجداول من المتصفح (RLS بلا سياسات + سحب الصلاحيات).
-- كل العمليات عبر دوال RPC بـ security definer تتحقق من رمز اللاعب السري (token).
-- الشخصية السرية تُسند خادميًا ولا تصل إلا لصاحبها؛ خيارات التخمين تولّد خادميًا
-- وتُحفظ لكل مخمّن، و«احذف خيار» مرة واحدة بالجولة خادميًا ولا تتجدد بالتحديث.
-- قفل صف الغرفة (for update) في كل عملية يمنع مضاعفة النقاط بالضغط المزدوج.
-- الغرف تُحذف بعد يومين عند إنشاء غرفة جديدة.

create table if not exists public.taq_rooms (
  code text primary key,
  phase text not null default 'lobby'
    check (phase in ('lobby','writing','guessing','results','finished','ended')),
  pack text not null default 'mixed' check (pack in ('mixed','daily','work','fun')),
  total_rounds int not null default 3 check (total_rounds in (3,5,7)),
  round_no int not null default 0,
  match_no int not null default 1,
  host_id uuid,
  question text,
  question_id text,
  used_questions jsonb not null default '[]'::jsonb,
  deadline timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.taq_players (
  id uuid primary key default gen_random_uuid(),
  room_code text not null references public.taq_rooms(code) on delete cascade,
  name text not null,
  token text not null,
  join_key text not null,
  is_host boolean not null default false,
  active boolean not null default true,
  score int not null default 0,
  last_character text,
  lifeline_match int,
  lifeline_round int,
  lifeline_answer_key text,
  lifeline_removed text,
  created_at timestamptz not null default now(),
  unique (room_code, join_key)
);

create table if not exists public.taq_characters (
  name text primary key,
  emoji text not null,
  grp text not null,
  starters jsonb not null default '[]'::jsonb
);

create table if not exists public.taq_questions (
  id text primary key,
  pack text not null check (pack in ('daily','work','fun')),
  question text not null
);

create table if not exists public.taq_assignments (
  room_code text not null references public.taq_rooms(code) on delete cascade,
  match_no int not null,
  round_no int not null,
  player_id uuid not null,
  character text not null,
  answer text,
  answer_key text not null,
  sort_key double precision not null default random(),
  skipped boolean not null default false,
  guess_done boolean not null default false,
  primary key (room_code, match_no, round_no, player_id),
  unique (room_code, match_no, round_no, answer_key)
);

create table if not exists public.taq_guesses (
  room_code text not null references public.taq_rooms(code) on delete cascade,
  match_no int not null,
  round_no int not null,
  guesser_id uuid not null,
  answer_key text not null,
  guessed_character text not null,
  primary key (room_code, match_no, round_no, guesser_id, answer_key)
);

-- خيارات التخمين المحفوظة لكل مخمّن وإجابة: تولّد مرة واحدة خادميًا بترتيب عشوائي
-- حضور المضيف/اللاعبين، تقدّم تلقائي من النتائج، ولقطة نقاط ثابتة للجولة
alter table public.taq_players
  add column if not exists last_seen_at timestamptz not null default now();
alter table public.taq_rooms
  add column if not exists results_since timestamptz,
  add column if not exists reveal_snapshot jsonb,
  add column if not exists round_points_snapshot jsonb,
  add column if not exists results_players_snapshot jsonb;

create table if not exists public.taq_guess_options (
  room_code text not null references public.taq_rooms(code) on delete cascade,
  match_no int not null,
  round_no int not null,
  guesser_id uuid not null,
  answer_key text not null,
  options jsonb not null,
  primary key (room_code, match_no, round_no, guesser_id, answer_key)
);

alter table public.taq_rooms enable row level security;
alter table public.taq_players enable row level security;
alter table public.taq_characters enable row level security;
alter table public.taq_questions enable row level security;
alter table public.taq_assignments enable row level security;
alter table public.taq_guesses enable row level security;
alter table public.taq_guess_options enable row level security;

revoke all on public.taq_rooms, public.taq_players, public.taq_characters,
  public.taq_questions, public.taq_assignments, public.taq_guesses,
  public.taq_guess_options from anon, authenticated, public;

-- بذرة الشخصيات الـ٤٢ (نفس الأصلية) والأسئلة (٢٨ لكل حزمة)
insert into public.taq_characters(name, emoji, grp, starters) values
  ('معلّق مباراة', '🎙️', 'sports', '["يا سلام يا سلام! وش هاللحظة التاريخية…", "الكرة الآن عند… والجماهير على أعصابها!"]'::jsonb),
  ('مذيع أخبار عاجلة', '🚨', 'media', '["عاجل الآن: وردنا قبل قليل أن…", "نتابع معكم هذا التطور المفاجئ، حيث…"]'::jsonb),
  ('جدّة حنونة', '👵', 'elders', '["يا حبيبي يا وليدي، تعال اجلس جنبي…", "الله يرضى عليك، اسمع كلام جدّتك…"]'::jsonb),
  ('طفل عمره خمس سنوات', '🧒', 'kids', '["أنا أبغى… أبغى الحين! وبعدين ألعب…", "ماما قالت لي لا، بس أنا سويت كذا…"]'::jsonb),
  ('مدير تنفيذي', '💼', 'boss', '["وفق مؤشرات الأداء لهذا الربع، قررنا…", "الهدف الاستراتيجي واضح: نرفع الكفاءة ونقلل…"]'::jsonb),
  ('شيخ قبيلة', '🐪', 'majlis', '["يا الربع، المجلس مجلسكم والقهوة قهوتكم…", "من جاءنا حيّاه الله، والسالفة عندي…"]'::jsonb),
  ('شيف مطعم فاخر', '👨‍🍳', 'food', '["السرّ كله بالتتبيلة، ولمسة أخيرة من…", "نقدّم الطبق على نار هادية حتى يتشرب…"]'::jsonb),
  ('كابتن طيّارة', '✈️', 'travel', '["أهلًا بكم على متن رحلتنا، نرجو ربط الأحزمة…", "من قمرة القيادة أحدثكم: الأجواء صافية و…"]'::jsonb),
  ('بائع بسوق شعبي', '🛍️', 'sales', '["تفضّل يا طيّب! اليوم العرض ما يتفوّت…", "آخر سعر؟ والله ما تلقى مثله بالسوق كله…"]'::jsonb),
  ('أستاذ جامعة', '🎓', 'teach', '["كما أثبتت الدراسات الحديثة في هذا المجال…", "لو رجعنا للنظريات الأساسية، نجد أن…"]'::jsonb),
  ('مؤثر سوشيال ميديا', '📱', 'media', '["يا جماعة لا تنسون اللايك والاشتراك! اليوم…", "هذا الفيديو بيغيّر حياتكم، اسمعوني للآخر…"]'::jsonb),
  ('راعي غنم', '🐑', 'desert', '["الغنم تعرف صوتي، وأنا أعرف كل وحدة باسمها…", "بالبر ما فيه إلا الصبر والسماء والهوا…"]'::jsonb),
  ('طبيب أسنان', '🦷', 'health', '["افتح فمك شوي… أيوه كذا، لا تخاف…", "هذي السن تحتاج حشوة، ولو تأخرت بيصير…"]'::jsonb),
  ('محقق شرطة', '🕵️', 'law', '["الأدلة ما تكذب، والبصمات تقول إن…", "كل المشتبهين عندهم دافع، لكن واحد بس…"]'::jsonb),
  ('شاعر نبطي', '📜', 'poet', '["يا صاحبي والوقت ما يرحم أحد…", "أبياتي تقول والقلب شاهد على…"]'::jsonb),
  ('مدرب كرة قدم', '⚽', 'sports', '["الخطة واضحة: ضغط عالي من أول دقيقة…", "قلت للعيال بالاستراحة: العبوا بروح و…"]'::jsonb),
  ('عريس ليلة زواجه', '🤵', 'wedding', '["اليوم أسعد يوم بحياتي، وقلبي يدق…", "من بكرا تبدأ الحياة الجديدة، وأنا جاهز…"]'::jsonb),
  ('جدّ يحكي قصص زمان', '👴', 'elders', '["أيامنا يا ولدي ما كان فيه جوالات، كنا…", "أذكر سنة من السنين، يوم كنا صغار…"]'::jsonb),
  ('موظف خدمة عملاء', '🎧', 'service', '["شكرًا لتواصلك معنا، كيف أقدر أخدمك اليوم؟", "أعتذر عن الإزعاج، طلبك قيد المعالجة و…"]'::jsonb),
  ('سائق تاكسي', '🚕', 'drive', '["اركب يا طيّب، وين المشوار؟ الزحمة اليوم…", "أنا أعرف مختصرات ما يعرفها أحد بالمدينة…"]'::jsonb),
  ('حكم مباراة', '🟥', 'sports', '["القرار نهائي، والفار أكّد لي إن…", "صفّرتي ما ترجع، واللعب النظيف أولًا…"]'::jsonb),
  ('رائد فضاء', '🚀', 'space', '["من محطة الفضاء أحدثكم، الأرض تبدو…", "انعدام الجاذبية علّمني أن…"]'::jsonb),
  ('صياد سمك', '🎣', 'sea', '["البحر اليوم هادي، والسمك يعضّ من الفجر…", "رميت الشبك وانتظرت، وفجأة حسّيت…"]'::jsonb),
  ('حلاق الحي', '💈', 'barber', '["اجلس يا بطل، نفس القصّة المعتادة؟", "سمعت آخر أخبار الحي؟ يقولون إن…"]'::jsonb),
  ('مذيع طقس', '🌦️', 'media', '["درجات الحرارة اليوم أعلى من المعدل، مع رياح…", "نتوقع أمطارًا متفرقة على المناطق…"]'::jsonb),
  ('مقدم برامج مسابقات', '🎤', 'media', '["السؤال بمليون! والإجابة الصحيحة هي…", "الجمهور متحمس، والمتسابق يفكّر… هل يستعين بصديق؟"]'::jsonb),
  ('بائع سيارات مستعملة', '🚗', 'sales', '["السيارة نظيفة، مالك واحد، ما دخلت ورشة…", "الممشى قليل والمكينة على الشرط، بس…"]'::jsonb),
  ('خبير اقتصادي', '📈', 'money', '["مؤشرات السوق تشير إلى تصحيح قادم، لأن…", "لو نظرنا للتضخم والسيولة، نستنتج أن…"]'::jsonb),
  ('أم تدور على عيالها بالسوق', '🛒', 'mom', '["يا عيال! وين رحتوا؟ لا تبتعدون عني…", "قلت لكم امسكوا يدي، السوق زحمة و…"]'::jsonb),
  ('مراهق مدمن ألعاب', '🎮', 'kids', '["بس جيم واحد أخير وأقوم، وعد! أنا الحين…", "وصلت ليفل ما وصله أحد من الشباب، لأني…"]'::jsonb),
  ('جار فضولي', '👀', 'neighbor', '["سمعت صوت عندكم أمس، عسى ما شر؟", "شفت سيارة غريبة عند بابكم، مين جاكم؟"]'::jsonb),
  ('عامل توصيل مستعجل', '🛵', 'delivery', '["أنا تحت البيت الحين، انزل بسرعة لأن…", "الطلب معي والوقت يمشي، الموقع يقول…"]'::jsonb),
  ('مصوّر أفراح', '📸', 'photo', '["ابتسموا! أيوه كذا، اللقطة هذي بتكون…", "الإضاءة ممتازة، بس ناقصنا لحظة عفوية…"]'::jsonb),
  ('بطل أفلام أكشن', '💥', 'action', '["ما عندي وقت للكلام، المهمة تبدأ الآن…", "انفجر كل شي حولي، لكني مشيت ببطء و…"]'::jsonb),
  ('عجوز بالقهوة الشعبية', '🫖', 'elders', '["هات الشاي يا ولد، وخلّنا نسولف عن…", "القهوة هذي أعرفها من خمسين سنة، و…"]'::jsonb),
  ('طالب ليلة الاختبار', '📚', 'kids', '["باقي خمس فصول وما فتحت الكتاب، بس أنا…", "القهوة ثالث كوب، والمذاكرة تبدأ بعد…"]'::jsonb),
  ('مدير موارد بشرية', '🗂️', 'boss', '["ثقافة بيئة العمل عندنا تقوم على…", "بنقيّم الأداء هالربع بناءً على معايير…"]'::jsonb),
  ('راوي قصص أطفال', '🧸', 'teach', '["كان يا ما كان، في قديم الزمان…", "وفي يوم من الأيام، استيقظ الأرنب الصغير و…"]'::jsonb),
  ('مشجع كورة متحمس', '📣', 'sports', '["هذا فريقنا! ما ينهزم، والملعب يشهد…", "من المدرج أصرخ: يلا يا أبطال، باقي…"]'::jsonb),
  ('ميكانيكي سيارات', '🔧', 'fix', '["الصوت هذا من البواجي، اسمع… واضح؟", "افتح الكبوت وخلّني أشوف، المشكلة غالبًا…"]'::jsonb),
  ('بائع عطور', '🧴', 'sales', '["جرّب هالعود، ثباته يدوم يومين و…", "هذي الخلطة سرّية، مسك وعنبر و…"]'::jsonb),
  ('معلم ابتدائي', '🍎', 'teach', '["يا أبطال، افتحوا الكتاب صفحة… ومن يجاوب؟", "أحسنتم! التصفيق للي حلّ الواجب، و…"]'::jsonb)
on conflict (name) do update set emoji=excluded.emoji, grp=excluded.grp, starters=excluded.starters;

insert into public.taq_questions(id, pack, question) values
  ('daily:0', 'daily', 'كيف تعتذر عن التأخير؟'),
  ('daily:1', 'daily', 'وش تقول إذا انقطع النت فجأة؟'),
  ('daily:2', 'daily', 'كيف تطلب قهوة على ذوقك؟'),
  ('daily:3', 'daily', 'وش ردّك إذا أحد قال لك: أنت تغيّرت؟'),
  ('daily:4', 'daily', 'كيف تقنع أحد يصحى بدري؟'),
  ('daily:5', 'daily', 'وش تقول لما يخلص شحن جوالك؟'),
  ('daily:6', 'daily', 'كيف تشتكي من الزحمة؟'),
  ('daily:7', 'daily', 'وش خطتك ليوم إجازة مثالي؟'),
  ('daily:8', 'daily', 'كيف تودّع ضيوفك آخر الليل؟'),
  ('daily:9', 'daily', 'وش تقول إذا نسيت اسم اللي قدامك؟'),
  ('daily:10', 'daily', 'كيف تعلّم أحد يسوي شاي مضبوط؟'),
  ('daily:11', 'daily', 'وش أول شي تسويه إذا فزت بمليون؟'),
  ('daily:12', 'daily', 'كيف تتعامل مع جارك إذا صوته عالٍ آخر الليل؟'),
  ('daily:13', 'daily', 'وش تقول إذا ضيّعت مفتاح سيارتك؟'),
  ('daily:14', 'daily', 'كيف تقنع نفسك تروح النادي؟'),
  ('daily:15', 'daily', 'وش ردّك إذا أحد مدح طبخك؟'),
  ('daily:16', 'daily', 'كيف تختار مطعم للعشاء؟'),
  ('daily:17', 'daily', 'وش تسوي إذا تأخر طلبك بالمطعم؟'),
  ('daily:18', 'daily', 'كيف ترتّب غرفتك قبل الضيوف؟'),
  ('daily:19', 'daily', 'وش تقول لما تنسى موعد مهم؟'),
  ('daily:20', 'daily', 'كيف تتعامل مع حر الصيف؟'),
  ('daily:21', 'daily', 'وش خطتك إذا خلصت قهوتك الصباح؟'),
  ('daily:22', 'daily', 'كيف تطلب من أخوك يساعدك بنقل أغراض؟'),
  ('daily:23', 'daily', 'وش تقول إذا لقيت محفظة بالشارع؟'),
  ('daily:24', 'daily', 'كيف تصحّي أحد نايم عن موعده؟'),
  ('daily:25', 'daily', 'وش أمنيتك ليومك العادي؟'),
  ('daily:26', 'daily', 'كيف تشتري هدية لشخص ما تعرف ذوقه؟'),
  ('daily:27', 'daily', 'وش تقول إذا أحد أخذ مكانك بالموقف؟')
on conflict (id) do update set pack=excluded.pack, question=excluded.question;

insert into public.taq_questions(id, pack, question) values
  ('work:0', 'work', 'كيف تطلب إجازة من مديرك؟'),
  ('work:1', 'work', 'وش تقول بأول يوم دوام؟'),
  ('work:2', 'work', 'كيف تشرح تأخر المشروع؟'),
  ('work:3', 'work', 'وش نصيحتك لموظف جديد؟'),
  ('work:4', 'work', 'كيف تطلب زيادة راتب؟'),
  ('work:5', 'work', 'وش تقول باجتماع ما تعرف وش موضوعه؟'),
  ('work:6', 'work', 'كيف تتعامل مع زميل يزعجك؟'),
  ('work:7', 'work', 'وش خطتك قبل الاختبار بيوم؟'),
  ('work:8', 'work', 'كيف تقدّم نفسك بمقابلة وظيفية؟'),
  ('work:9', 'work', 'وش تقول إذا علّق الكمبيوتر وقت التسليم؟'),
  ('work:10', 'work', 'كيف تقنع فريقك بفكرتك؟'),
  ('work:11', 'work', 'وش أهم درس تعلمته بالشغل؟'),
  ('work:12', 'work', 'كيف تتعامل مع اجتماع طويل ممل؟'),
  ('work:13', 'work', 'وش تقول إذا زميلك أخذ فكرتك؟'),
  ('work:14', 'work', 'كيف ترتّب أولوياتك بيوم مزدحم؟'),
  ('work:15', 'work', 'وش نصيحتك قبل عرض تقديمي مهم؟'),
  ('work:16', 'work', 'كيف تعتذر عن خطأ بالشغل؟'),
  ('work:17', 'work', 'وش تقول لمديرك إذا الشغل فوق طاقتك؟'),
  ('work:18', 'work', 'كيف تذاكر مادة صعبة؟'),
  ('work:19', 'work', 'وش تسوي إذا نسيت واجبك؟'),
  ('work:20', 'work', 'كيف تتعامل مع عميل غاضب؟'),
  ('work:21', 'work', 'وش خطتك لتطوير نفسك مهنيًا؟'),
  ('work:22', 'work', 'كيف تطلب مساعدة من زميلك؟'),
  ('work:23', 'work', 'وش تقول بأول اجتماع مع فريق جديد؟'),
  ('work:24', 'work', 'كيف تحتفل بإنجاز صغير بالدوام؟'),
  ('work:25', 'work', 'وش أهم شي ببيئة عمل مريحة؟'),
  ('work:26', 'work', 'كيف تقنع أهلك بتخصصك الدراسي؟'),
  ('work:27', 'work', 'وش تقول إذا تأخرت عن محاضرة؟')
on conflict (id) do update set pack=excluded.pack, question=excluded.question;

insert into public.taq_questions(id, pack, question) values
  ('fun:0', 'fun', 'كيف تحتفل بعد فوز فريقك؟'),
  ('fun:1', 'fun', 'وش تقول قبل ما تنط بالمسبح؟'),
  ('fun:2', 'fun', 'كيف تصف أكلة ما عجبتك بأدب؟'),
  ('fun:3', 'fun', 'وش خطتك للكشتة الجاية؟'),
  ('fun:4', 'fun', 'كيف تغني وانت بالسيارة؟'),
  ('fun:5', 'fun', 'وش تقول لصاحبك إذا خسر بالبلايستيشن؟'),
  ('fun:6', 'fun', 'كيف تطلب آخر حبة سمبوسة؟'),
  ('fun:7', 'fun', 'وش ردّك إذا أحد صوّرك وانت تاكل؟'),
  ('fun:8', 'fun', 'كيف تقنع الشباب يطلعون طلعة؟'),
  ('fun:9', 'fun', 'وش تقول بأول دقيقة من رحلة برية؟'),
  ('fun:10', 'fun', 'كيف تعلّق على مباراة حماسية؟'),
  ('fun:11', 'fun', 'وش أمنيتك لو عندك مصباح سحري؟'),
  ('fun:12', 'fun', 'كيف تختار فيلم لليلة مع الشلة؟'),
  ('fun:13', 'fun', 'وش تقول إذا فزت بلعبة ورق؟'),
  ('fun:14', 'fun', 'كيف تصف رحلتك المثالية؟'),
  ('fun:15', 'fun', 'وش خطتك لعيد ميلاد صاحبك؟'),
  ('fun:16', 'fun', 'كيف تغني قدام الجمهور؟'),
  ('fun:17', 'fun', 'وش تقول إذا شفت نجمك المفضل؟'),
  ('fun:18', 'fun', 'كيف تطلب صورة مع لاعبك المفضل؟'),
  ('fun:19', 'fun', 'وش ردّك إذا أحد تحداك بسباق؟'),
  ('fun:20', 'fun', 'كيف تحتفل بنهاية الأسبوع؟'),
  ('fun:21', 'fun', 'وش تقول قبل ركوب لعبة مخيفة؟'),
  ('fun:22', 'fun', 'كيف تختار أغنية للطريق؟'),
  ('fun:23', 'fun', 'وش خطتك لو صرت مشهور ليوم واحد؟'),
  ('fun:24', 'fun', 'كيف تعلّم صاحبك لعبة جديدة؟'),
  ('fun:25', 'fun', 'وش تقول إذا خسرت تحدي الشلة؟'),
  ('fun:26', 'fun', 'كيف تصف أحلى كشتة مرت عليك؟'),
  ('fun:27', 'fun', 'وش أمنيتك للموسم الجاي لفريقك؟')
on conflict (id) do update set pack=excluded.pack, question=excluded.question;


-- ===== أدوات داخلية =====

create or replace function public.taq__norm(p text) returns text
language sql immutable as $$
  select trim(regexp_replace(
    translate(coalesce(p,''),
      'إأآةىؤئًٌٍَُِّْٰـ',
      'اااهيوي'),
    '\s+', ' ', 'g'));
$$;

create or replace function public.taq__code() returns text
language plpgsql as $$
declare chars text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; c text := ''; i int;
begin
  for i in 1..4 loop
    c := c || substr(chars, 1 + floor(random()*length(chars))::int, 1);
  end loop;
  return c;
end $$;

-- قفل الغرفة + التحقق من اللاعب ورمزه؛ يرفع خطأ عربيًا عند الفشل
create or replace function public.taq__auth(p_code text, p_player_id uuid, p_token text)
returns public.taq_players language plpgsql security definer set search_path = public as $$
declare r public.taq_rooms; pl public.taq_players;
begin
  select * into r from public.taq_rooms where code = upper(trim(p_code)) for update;
  if not found then raise exception 'ما لقينا غرفة بهالرمز، تأكد منه وحاول مرة ثانية'; end if;
  select * into pl from public.taq_players
   where id = p_player_id and room_code = r.code;
  if not found or pl.token <> coalesce(p_token,'') or not pl.active then
    raise exception 'جلستك بالغرفة انتهت، ادخل من جديد';
  end if;
  -- نبضة حضور: الاستطلاع الدوري يحدّث آخر نشاط (بحد أقصى مرة كل ٥ ثوانٍ)
  update public.taq_players set last_seen_at = now()
   where id = pl.id and last_seen_at < now() - interval '5 seconds';
  return pl;
end $$;

create or replace function public.taq__room(p_code text) returns public.taq_rooms
language sql security definer set search_path = public as $$
  select * from public.taq_rooms where code = upper(trim(p_code));
$$;

-- نقل المضيف إذا خرج أو غاب دون خروج (لا نبضة منذ ٢٥ ثانية)
-- لأقدم لاعب نشط حاضر فعلًا (نبضة خلال ١٥ ثانية)
create or replace function public.taq__ensure_host(p_code text) returns void
language plpgsql security definer set search_path = public as $$
declare r public.taq_rooms; nxt uuid; host_ok boolean;
begin
  select * into r from public.taq_rooms where code = p_code;
  select exists (
    select 1 from public.taq_players
     where id = r.host_id and room_code = p_code and active
       and last_seen_at >= now() - interval '25 seconds'
  ) into host_ok;
  if host_ok then return; end if;
  select id into nxt from public.taq_players
   where room_code = p_code and active
     and last_seen_at >= now() - interval '15 seconds'
   order by created_at, id limit 1;
  if nxt is null or nxt = r.host_id then return; end if;
  update public.taq_players set is_host = (id = nxt) where room_code = p_code;
  update public.taq_rooms set host_id = nxt, updated_at = now() where code = p_code;
end $$;

-- إنهاء التخمين وحساب النقاط مرة واحدة فقط، مع لقطة ثابتة للكشف والنقاط
-- حتى لا يغيّر خروج لاحق بالنتيجة عرضَ نقاط الجولة المحسوبة.
-- المؤهلون = نشطون ولهم إسناد شخصية بهالجولة (العائد بنص الجولة لا يشارك).
create or replace function public.taq__finish_guessing(p_code text) returns void
language plpgsql security definer set search_path = public as $$
declare r public.taq_rooms;
begin
  select * into r from public.taq_rooms where code = p_code;
  if r.phase not in ('writing','guessing') then return; end if;
  -- نقاط المخمّن: +١ لكل تخمين صحيح (لا تخمين النفس، ولا من لا إسناد له)
  update public.taq_players p set score = p.score + coalesce((
    select count(*) from public.taq_guesses g
      join public.taq_assignments a
        on a.room_code = g.room_code and a.match_no = g.match_no
       and a.round_no = g.round_no and a.answer_key = g.answer_key
     where g.room_code = p_code and g.match_no = r.match_no and g.round_no = r.round_no
       and g.guesser_id = p.id and a.player_id <> p.id
       and g.guessed_character = a.character
  ),0)
  where p.room_code = p_code and p.active
    and exists (select 1 from public.taq_assignments x
                 where x.room_code = p_code and x.match_no = r.match_no
                   and x.round_no = r.round_no and x.player_id = p.id);
  -- مكافأة صاحب الإجابة: +٢ إذا عرفها نصف المؤهلين على الأقل
  update public.taq_players p set score = p.score + 2 * coalesce((
    select count(*) from public.taq_assignments a
     where a.room_code = p_code and a.match_no = r.match_no and a.round_no = r.round_no
       and a.player_id = p.id and a.answer is not null
       and (select count(*) from public.taq_players q
             join public.taq_assignments qa
               on qa.room_code = q.room_code and qa.match_no = r.match_no
              and qa.round_no = r.round_no and qa.player_id = q.id
             where q.room_code = p_code and q.active and q.id <> p.id) > 0
       and 2 * (select count(*) from public.taq_guesses g
                 join public.taq_players q on q.id = g.guesser_id and q.active
                 join public.taq_assignments qa
                   on qa.room_code = q.room_code and qa.match_no = r.match_no
                  and qa.round_no = r.round_no and qa.player_id = q.id
                where g.room_code = p_code and g.match_no = r.match_no
                  and g.round_no = r.round_no and g.answer_key = a.answer_key
                  and g.guessed_character = a.character)
           >= (select count(*) from public.taq_players q
                join public.taq_assignments qa
                  on qa.room_code = q.room_code and qa.match_no = r.match_no
                 and qa.round_no = r.round_no and qa.player_id = q.id
                where q.room_code = p_code and q.active and q.id <> p.id)
  ),0)
  where p.room_code = p_code and p.active;
  -- لقطة الكشف ونقاط الجولة والترتيب كما حُسبت الآن
  update public.taq_rooms set phase = 'results', deadline = null,
    results_since = now(), updated_at = now(),
    reveal_snapshot = coalesce((
      select jsonb_agg(jsonb_build_object(
        'key', x.answer_key, 'text', x.answer,
        'author_name', (select name from public.taq_players where id = x.player_id),
        'character', x.character,
        'emoji', (select emoji from public.taq_characters where name = x.character),
        'correct_guessers', coalesce((select jsonb_agg(p2.name order by p2.created_at)
          from public.taq_guesses g
          join public.taq_players p2 on p2.id = g.guesser_id and p2.active
          join public.taq_assignments qa
            on qa.room_code = p2.room_code and qa.match_no = r.match_no
           and qa.round_no = r.round_no and qa.player_id = p2.id
          where g.room_code = p_code and g.match_no = r.match_no
            and g.round_no = r.round_no and g.answer_key = x.answer_key
            and g.guessed_character = x.character), '[]'::jsonb),
        'total_guessers', (select count(*) from public.taq_players q
          join public.taq_assignments qa
            on qa.room_code = q.room_code and qa.match_no = r.match_no
           and qa.round_no = r.round_no and qa.player_id = q.id
          where q.room_code = p_code and q.active and q.id <> x.player_id),
        'author_bonus', (select count(*) from public.taq_players q
          join public.taq_assignments qa
            on qa.room_code = q.room_code and qa.match_no = r.match_no
           and qa.round_no = r.round_no and qa.player_id = q.id
          where q.room_code = p_code and q.active and q.id <> x.player_id) > 0
          and 2 * (select count(*) from public.taq_guesses g
                    join public.taq_players q on q.id = g.guesser_id and q.active
                    join public.taq_assignments qa
                      on qa.room_code = q.room_code and qa.match_no = r.match_no
                     and qa.round_no = r.round_no and qa.player_id = q.id
                   where g.room_code = p_code and g.match_no = r.match_no
                     and g.round_no = r.round_no and g.answer_key = x.answer_key
                     and g.guessed_character = x.character)
              >= (select count(*) from public.taq_players q
                   join public.taq_assignments qa
                     on qa.room_code = q.room_code and qa.match_no = r.match_no
                    and qa.round_no = r.round_no and qa.player_id = q.id
                   where q.room_code = p_code and q.active and q.id <> x.player_id)
      ) order by x.sort_key)
      from public.taq_assignments x
      where x.room_code = p_code and x.match_no = r.match_no and x.round_no = r.round_no
        and x.answer is not null), '[]'::jsonb),
    round_points_snapshot = coalesce((
      select jsonb_agg(jsonb_build_object('player_id', p.id, 'name', p.name,
        'points',
        (select count(*) from public.taq_guesses g
           join public.taq_assignments x
             on x.room_code = g.room_code and x.match_no = g.match_no
            and x.round_no = g.round_no and x.answer_key = g.answer_key
          where g.room_code = p_code and g.match_no = r.match_no and g.round_no = r.round_no
            and g.guesser_id = p.id and x.player_id <> p.id
            and g.guessed_character = x.character)
        + case when exists (
            select 1 from public.taq_assignments x
             where x.room_code = p_code and x.match_no = r.match_no
               and x.round_no = r.round_no and x.player_id = p.id and x.answer is not null
               and (select count(*) from public.taq_players q
                     join public.taq_assignments qa
                       on qa.room_code = q.room_code and qa.match_no = r.match_no
                      and qa.round_no = r.round_no and qa.player_id = q.id
                     where q.room_code = p_code and q.active and q.id <> p.id) > 0
               and 2 * (select count(*) from public.taq_guesses g
                         join public.taq_players q on q.id = g.guesser_id and q.active
                         join public.taq_assignments qa
                           on qa.room_code = q.room_code and qa.match_no = r.match_no
                          and qa.round_no = r.round_no and qa.player_id = q.id
                        where g.room_code = p_code and g.match_no = r.match_no
                          and g.round_no = r.round_no and g.answer_key = x.answer_key
                          and g.guessed_character = x.character)
                   >= (select count(*) from public.taq_players q
                        join public.taq_assignments qa
                          on qa.room_code = q.room_code and qa.match_no = r.match_no
                         and qa.round_no = r.round_no and qa.player_id = q.id
                        where q.room_code = p_code and q.active and q.id <> p.id))
          then 2 else 0 end
      ) order by p.created_at, p.id)
      from public.taq_players p
      where p.room_code = p_code and p.active
        and exists (select 1 from public.taq_assignments x
                     where x.room_code = p_code and x.match_no = r.match_no
                       and x.round_no = r.round_no and x.player_id = p.id)),
      '[]'::jsonb),
    results_players_snapshot = coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'score', p.score) order by p.created_at, p.id)
      from public.taq_players p where p.room_code = p_code and p.active), '[]'::jsonb)
   where code = p_code;
end $$;

-- تقدّم المرحلة عند اكتمال الجميع أو انتهاء المؤقت أو فرض المضيف
create or replace function public.taq__maybe_advance(p_code text, p_force boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare r public.taq_rooms; answered int; pending int;
begin
  select * into r from public.taq_rooms where code = p_code;
  if r.phase = 'writing' then
    select count(*) into pending from public.taq_assignments a
      join public.taq_players p on p.id = a.player_id and p.active
     where a.room_code = p_code and a.match_no = r.match_no and a.round_no = r.round_no
       and a.answer is null and not a.skipped;
    -- مهلة سماح ٨ ثوانٍ بعد المؤقت لوصول الإرسال التلقائي وإعادة المحاولة
    if p_force or pending = 0 or (r.deadline is not null and now() >= r.deadline + interval '8 seconds') then
      select count(*) into answered from public.taq_assignments
       where room_code = p_code and match_no = r.match_no and round_no = r.round_no
         and answer is not null;
      if answered < 2 then
        perform public.taq__finish_guessing(p_code);
      else
        update public.taq_rooms
           set phase = 'guessing', deadline = now() + interval '90 seconds', updated_at = now()
         where code = p_code;
      end if;
    end if;
  elsif r.phase = 'guessing' then
    select count(*) into pending from public.taq_assignments a
      join public.taq_players p on p.id = a.player_id and p.active
     where a.room_code = p_code and a.match_no = r.match_no and a.round_no = r.round_no
       and not a.guess_done;
    if p_force or pending = 0 or (r.deadline is not null and now() >= r.deadline + interval '8 seconds') then
      perform public.taq__finish_guessing(p_code);
    end if;
  elsif r.phase = 'results' then
    -- غياب المضيف لا يعلّق النتائج: تقدّم تلقائي بعد ٤٥ ثانية
    if p_force or (r.results_since is not null
                   and now() >= r.results_since + interval '45 seconds') then
      if r.round_no >= r.total_rounds then
        update public.taq_rooms set phase = 'finished', deadline = null, updated_at = now()
         where code = p_code;
      else
        perform public.taq__setup_round(p_code, r.round_no + 1);
      end if;
    end if;
  end if;
end $$;

-- تجهيز جولة: سؤال غير مكرر بالمباراة وإعادة المباراة، وشخصية لكل لاعب
-- لا تتكرر لنفس اللاعب جولتين متتاليتين، وتتجنب المجموعات المتشابهة قدر الإمكان
create or replace function public.taq__setup_round(p_code text, p_round int) returns void
language plpgsql security definer set search_path = public as $$
declare
  r public.taq_rooms; q record; pl record; ch record;
  used_chars text[] := '{}'; used_groups text[] := '{}';
begin
  select * into r from public.taq_rooms where code = p_code;
  select * into q from public.taq_questions
   where (r.pack = 'mixed' or pack = r.pack)
     and not (used_questions @> to_jsonb(id))
   order by random() limit 1;
  if not found then
    -- نفد البنك بعد مباريات كثيرة: صفّر المستخدم واختر من جديد
    update public.taq_rooms set used_questions = '[]'::jsonb where code = p_code;
    select * into q from public.taq_questions
     where (r.pack = 'mixed' or pack = r.pack) order by random() limit 1;
  end if;
  delete from public.taq_assignments
   where room_code = p_code and match_no = r.match_no and round_no = p_round;
  delete from public.taq_guesses
   where room_code = p_code and match_no = r.match_no and round_no = p_round;
  delete from public.taq_guess_options
   where room_code = p_code and match_no = r.match_no and round_no = p_round;
  for pl in
    select * from public.taq_players where room_code = p_code and active
     order by random()
  loop
    select * into ch from public.taq_characters c
     where not (c.name = any(used_chars))
       and c.name is distinct from pl.last_character
     order by (c.grp = any(used_groups)) asc, random() limit 1;
    if not found then
      select * into ch from public.taq_characters c
       where not (c.name = any(used_chars)) order by random() limit 1;
    end if;
    used_chars := used_chars || ch.name;
    used_groups := used_groups || ch.grp;
    insert into public.taq_assignments(room_code, match_no, round_no, player_id, character, answer_key)
    values (p_code, r.match_no, p_round, pl.id, ch.name,
            md5(random()::text || clock_timestamp()::text || pl.id::text));
    update public.taq_players set last_character = ch.name,
      lifeline_match = null, lifeline_round = null,
      lifeline_answer_key = null, lifeline_removed = null
     where id = pl.id;
  end loop;
  update public.taq_rooms set phase = 'writing', round_no = p_round,
    results_since = null, reveal_snapshot = null,
    round_points_snapshot = null, results_players_snapshot = null,
    question = q.question, question_id = q.id,
    used_questions = used_questions || to_jsonb(q.id),
    deadline = now() + interval '120 seconds', updated_at = now()
   where code = p_code;
end $$;

-- خروج/إزالة لاعب: استمرار اللعب، نقل مضيف، إنهاء لطيف تحت ٣ أثناء اللعب
create or replace function public.taq__depart(p_code text, p_player_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r public.taq_rooms; actives int;
begin
  select * into r from public.taq_rooms where code = p_code;
  update public.taq_players set active = false, is_host = false,
    last_seen_at = now() - interval '1 hour' where id = p_player_id;
  if r.phase = 'writing' then
    -- إجابة الكاتب المرسلة تبقى وتُخمّن؛ التخطي لمن لم يرسل بس
    update public.taq_assignments set skipped = true
     where room_code = p_code and match_no = r.match_no and round_no = r.round_no
       and player_id = p_player_id and answer is null;
  end if;
  if r.phase = 'guessing' then
    update public.taq_assignments set guess_done = true
     where room_code = p_code and match_no = r.match_no and round_no = r.round_no
       and player_id = p_player_id;
    delete from public.taq_guesses
     where room_code = p_code and match_no = r.match_no and round_no = r.round_no
       and guesser_id = p_player_id;
  end if;
  select count(*) into actives from public.taq_players
   where room_code = p_code and active;
  if actives = 0 then
    delete from public.taq_rooms where code = p_code;
    return;
  end if;
  perform public.taq__ensure_host(p_code);
  if actives < 3 and r.phase in ('writing','guessing','results') then
    update public.taq_rooms set phase = 'ended', deadline = null, updated_at = now()
     where code = p_code;
    return;
  end if;
  perform public.taq__maybe_advance(p_code);
end $$;

-- ===== واجهة RPC للعميل =====

create or replace function public.taq_create_room(
  p_name text, p_pack text, p_rounds int, p_join_key text, p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c text; pid uuid; tries int := 0;
begin
  if coalesce(trim(p_name),'') = '' then raise exception 'اكتب اسمك أول'; end if;
  if p_pack not in ('mixed','daily','work','fun') then raise exception 'حزمة غير صالحة'; end if;
  if p_rounds not in (3,5,7) then raise exception 'عدد جولات غير صالح'; end if;
  delete from public.taq_rooms where created_at < now() - interval '2 days';
  loop
    c := public.taq__code(); tries := tries + 1;
    exit when not exists (select 1 from public.taq_rooms where code = c) or tries > 20;
  end loop;
  insert into public.taq_rooms(code, pack, total_rounds) values (c, p_pack, p_rounds);
  insert into public.taq_players(room_code, name, token, join_key, is_host)
  values (c, left(trim(p_name),20), p_token, p_join_key, true) returning id into pid;
  update public.taq_rooms set host_id = pid where code = c;
  return jsonb_build_object('code', c, 'player_id', pid);
end $$;

create or replace function public.taq_join_room(
  p_code text, p_name text, p_join_key text, p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r public.taq_rooms; pl public.taq_players; actives int;
begin
  if coalesce(trim(p_name),'') = '' then raise exception 'اكتب اسمك أول'; end if;
  select * into r from public.taq_rooms where code = upper(trim(p_code)) for update;
  if not found then raise exception 'ما لقينا غرفة بهالرمز، تأكد منه وحاول مرة ثانية'; end if;
  -- إعادة دخول بنفس المفتاح (تحديث صفحة/انقطاع): نفس اللاعب دون تكرار
  select * into pl from public.taq_players
   where room_code = r.code and join_key = p_join_key;
  if found then
    if not pl.active then
      -- إعادة الدخول تحترم حد ٨ مثل الدخول الجديد
      select count(*) into actives from public.taq_players
       where room_code = r.code and active;
      if actives >= 8 then raise exception 'الغرفة مليانة، الحد الأقصى ٨ لاعبين'; end if;
    end if;
    update public.taq_players set active = true, token = p_token, last_seen_at = now()
     where id = pl.id;
    perform public.taq__ensure_host(r.code);
    return jsonb_build_object('code', r.code, 'player_id', pl.id, 'rejoined', true);
  end if;
  if r.phase <> 'lobby' then
    raise exception 'اللعبة بدأت خلاص، انتظر غرفة جديدة';
  end if;
  select count(*) into actives from public.taq_players
   where room_code = r.code and active;
  if actives >= 8 then raise exception 'الغرفة مليانة، الحد الأقصى ٨ لاعبين'; end if;
  if exists (select 1 from public.taq_players
              where room_code = r.code and active
                and public.taq__norm(name) = public.taq__norm(p_name)) then
    raise exception 'فيه لاعب بنفس الاسم بالغرفة، غيّر اسمك شوي';
  end if;
  insert into public.taq_players(room_code, name, token, join_key)
  values (r.code, left(trim(p_name),20), p_token, p_join_key) returning id into pl.id;
  perform public.taq__ensure_host(r.code);
  return jsonb_build_object('code', r.code, 'player_id', pl.id);
end $$;

create or replace function public.taq_update_settings(
  p_code text, p_player_id uuid, p_token text, p_pack text, p_rounds int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare pl public.taq_players; r public.taq_rooms;
begin
  pl := public.taq__auth(p_code, p_player_id, p_token);
  r := public.taq__room(p_code);
  if r.host_id <> pl.id then raise exception 'بس المضيف يقدر يغيّر الإعدادات'; end if;
  if r.phase <> 'lobby' then raise exception 'الإعدادات تتغير بغرفة الانتظار بس'; end if;
  if p_pack not in ('mixed','daily','work','fun') or p_rounds not in (3,5,7) then
    raise exception 'إعدادات غير صالحة';
  end if;
  update public.taq_rooms set pack = p_pack, total_rounds = p_rounds, updated_at = now()
   where code = r.code;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.taq_start(p_code text, p_player_id uuid, p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare pl public.taq_players; r public.taq_rooms; actives int;
begin
  pl := public.taq__auth(p_code, p_player_id, p_token);
  r := public.taq__room(p_code);
  if r.host_id <> pl.id then raise exception 'بس المضيف يقدر يبدأ اللعبة'; end if;
  if r.phase <> 'lobby' then raise exception 'اللعبة بدأت خلاص'; end if;
  select count(*) into actives from public.taq_players
   where room_code = r.code and active;
  if actives < 3 then raise exception 'تحتاجون ٣ لاعبين على الأقل عشان تبدأ اللعبة'; end if;
  update public.taq_players set score = 0 where room_code = r.code;
  perform public.taq__setup_round(r.code, 1);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.taq_submit_answer(
  p_code text, p_player_id uuid, p_token text, p_answer text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare pl public.taq_players; r public.taq_rooms; a public.taq_assignments;
begin
  pl := public.taq__auth(p_code, p_player_id, p_token);
  r := public.taq__room(p_code);
  if r.phase <> 'writing' then raise exception 'انتهى وقت الكتابة'; end if;
  if r.deadline is not null and now() > r.deadline + interval '8 seconds' then
    raise exception 'انتهى وقت الكتابة';
  end if;
  select * into a from public.taq_assignments
   where room_code = r.code and match_no = r.match_no and round_no = r.round_no
     and player_id = pl.id;
  if not found then raise exception 'ما لك شخصية بهالجولة'; end if;
  if coalesce(trim(p_answer),'') = '' then raise exception 'اكتب إجابتك أول'; end if;
  if position(public.taq__norm(a.character) in public.taq__norm(p_answer)) > 0 then
    raise exception 'لا تذكر اسم شخصيتك بالإجابة، خلّهم يخمّنون!';
  end if;
  update public.taq_assignments
     set answer = left(trim(p_answer),140), skipped = false
   where room_code = r.code and match_no = r.match_no and round_no = r.round_no
     and player_id = pl.id;
  perform public.taq__maybe_advance(r.code);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.taq_use_lifeline(
  p_code text, p_player_id uuid, p_token text, p_answer_key text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare pl public.taq_players; r public.taq_rooms; a public.taq_assignments;
  opts jsonb; removed text;
begin
  pl := public.taq__auth(p_code, p_player_id, p_token);
  r := public.taq__room(p_code);
  if r.phase <> 'guessing' then raise exception 'انتهى وقت التخمين'; end if;
  if r.deadline is not null and now() > r.deadline + interval '8 seconds' then
    raise exception 'انتهى وقت التخمين';
  end if;
  if not exists (select 1 from public.taq_assignments
                  where room_code = r.code and match_no = r.match_no
                    and round_no = r.round_no and player_id = pl.id) then
    raise exception 'تنتظر الجولة الجاية، ما تشارك بتخمين هالجولة';
  end if;
  if pl.lifeline_match = r.match_no and pl.lifeline_round = r.round_no then
    -- استُخدمت أصلًا هالجولة: أعد نفس المحذوف دون تجديد
    return jsonb_build_object('removed', pl.lifeline_removed,
                              'answer_key', pl.lifeline_answer_key, 'already', true);
  end if;
  select * into a from public.taq_assignments
   where room_code = r.code and match_no = r.match_no and round_no = r.round_no
     and answer_key = p_answer_key and answer is not null and player_id <> pl.id;
  if not found then raise exception 'إجابة غير صالحة'; end if;
  select options into opts from public.taq_guess_options
   where room_code = r.code and match_no = r.match_no and round_no = r.round_no
     and guesser_id = pl.id and answer_key = p_answer_key;
  if opts is null then raise exception 'خمّن أول ثم استخدم الحذف'; end if;
  select x->>'name' into removed from jsonb_array_elements(opts) x
   where x->>'name' <> a.character order by random() limit 1;
  update public.taq_players set lifeline_match = r.match_no, lifeline_round = r.round_no,
    lifeline_answer_key = p_answer_key, lifeline_removed = removed
   where id = pl.id;
  return jsonb_build_object('removed', removed, 'answer_key', p_answer_key);
end $$;

create or replace function public.taq_submit_guesses(
  p_code text, p_player_id uuid, p_token text, p_guesses jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare pl public.taq_players; r public.taq_rooms; g jsonb; a public.taq_assignments; opts jsonb;
begin
  pl := public.taq__auth(p_code, p_player_id, p_token);
  r := public.taq__room(p_code);
  if r.phase <> 'guessing' then raise exception 'انتهى وقت التخمين'; end if;
  if r.deadline is not null and now() > r.deadline + interval '8 seconds' then
    raise exception 'انتهى وقت التخمين';
  end if;
  if not exists (select 1 from public.taq_assignments
                  where room_code = r.code and match_no = r.match_no
                    and round_no = r.round_no and player_id = pl.id) then
    raise exception 'تنتظر الجولة الجاية، ما تشارك بتخمين هالجولة';
  end if;
  -- إرسال جزئي مقبول (إرسال تلقائي عند انتهاء المؤقت يحفظ ما اختير)
  for g in select * from jsonb_array_elements(coalesce(p_guesses,'[]'::jsonb)) loop
    select * into a from public.taq_assignments
     where room_code = r.code and match_no = r.match_no and round_no = r.round_no
       and answer_key = g->>'answer_key' and answer is not null and player_id <> pl.id;
    if not found then raise exception 'تخمين غير صالح'; end if;
    select options into opts from public.taq_guess_options
     where room_code = r.code and match_no = r.match_no and round_no = r.round_no
       and guesser_id = pl.id and answer_key = g->>'answer_key';
    if opts is null or not exists (
      select 1 from jsonb_array_elements(opts) x where x->>'name' = g->>'character') then
      raise exception 'اختر من الخيارات اللي قدامك';
    end if;
    insert into public.taq_guesses(room_code, match_no, round_no, guesser_id, answer_key, guessed_character)
    values (r.code, r.match_no, r.round_no, pl.id, g->>'answer_key', g->>'character')
    on conflict (room_code, match_no, round_no, guesser_id, answer_key)
    do update set guessed_character = excluded.guessed_character;
  end loop;
  update public.taq_assignments set guess_done = true
   where room_code = r.code and match_no = r.match_no and round_no = r.round_no
     and player_id = pl.id;
  perform public.taq__maybe_advance(r.code);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.taq_advance(p_code text, p_player_id uuid, p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare pl public.taq_players; r public.taq_rooms;
begin
  pl := public.taq__auth(p_code, p_player_id, p_token);
  r := public.taq__room(p_code);
  if r.host_id <> pl.id then raise exception 'بس المضيف يقدر ينقل اللعبة'; end if;
  if r.phase in ('writing','guessing') then
    perform public.taq__maybe_advance(r.code, true);
  elsif r.phase = 'results' then
    perform public.taq__maybe_advance(r.code, true);
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- إعادة مباراة نظيفة: بيانات الجولات القديمة تُحذف، الأسئلة المستخدمة تبقى
-- حتى لا تتكرر، وآخر شخصية لكل لاعب تبقى حتى لا تتكرر له أول جولة
create or replace function public.taq_rematch(p_code text, p_player_id uuid, p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare pl public.taq_players; r public.taq_rooms;
begin
  pl := public.taq__auth(p_code, p_player_id, p_token);
  r := public.taq__room(p_code);
  if r.host_id <> pl.id then raise exception 'بس المضيف يقدر يعيد اللعبة'; end if;
  if r.phase not in ('finished','results','ended') then
    raise exception 'اللعبة لسا شغالة';
  end if;
  delete from public.taq_assignments where room_code = r.code;
  delete from public.taq_guesses where room_code = r.code;
  delete from public.taq_guess_options where room_code = r.code;
  update public.taq_players set score = 0,
    lifeline_match = null, lifeline_round = null,
    lifeline_answer_key = null, lifeline_removed = null
   where room_code = r.code;
  update public.taq_rooms set phase = 'lobby', round_no = 0,
    results_since = null, reveal_snapshot = null,
    round_points_snapshot = null, results_players_snapshot = null,
    match_no = match_no + 1, question = null, question_id = null,
    deadline = null, updated_at = now()
   where code = r.code;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.taq_leave(p_code text, p_player_id uuid, p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare pl public.taq_players; r public.taq_rooms;
begin
  pl := public.taq__auth(p_code, p_player_id, p_token);
  r := public.taq__room(p_code);
  perform public.taq__depart(r.code, pl.id);
  return jsonb_build_object('ok', true);
end $$;

-- المضيف: تخطي عالق بالمرحلة الحالية أو إزالته من الغرفة
create or replace function public.taq_host_player_action(
  p_code text, p_player_id uuid, p_token text, p_target_id uuid, p_action text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare pl public.taq_players; r public.taq_rooms;
begin
  pl := public.taq__auth(p_code, p_player_id, p_token);
  r := public.taq__room(p_code);
  if r.host_id <> pl.id then raise exception 'بس المضيف يقدر يسوي كذا'; end if;
  if p_target_id = pl.id then raise exception 'ما تقدر تسويها على نفسك'; end if;
  if not exists (select 1 from public.taq_players
                  where id = p_target_id and room_code = r.code and active) then
    raise exception 'اللاعب مو بالغرفة';
  end if;
  if p_action = 'remove' then
    perform public.taq__depart(r.code, p_target_id);
  elsif p_action = 'skip' then
    if r.phase = 'writing' then
      update public.taq_assignments set skipped = true
       where room_code = r.code and match_no = r.match_no and round_no = r.round_no
         and player_id = p_target_id and answer is null;
    elsif r.phase = 'guessing' then
      update public.taq_assignments set guess_done = true
       where room_code = r.code and match_no = r.match_no and round_no = r.round_no
         and player_id = p_target_id;
    else
      raise exception 'التخطي أثناء الكتابة أو التخمين بس';
    end if;
    perform public.taq__maybe_advance(r.code);
  else
    raise exception 'إجراء غير صالح';
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.taq_get_state(p_code text, p_player_id uuid, p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  pl public.taq_players; r public.taq_rooms; mine public.taq_assignments;
  a record; opts jsonb; decoys jsonb;
begin
  pl := public.taq__auth(p_code, p_player_id, p_token);
  perform public.taq__ensure_host(upper(trim(p_code)));
  perform public.taq__maybe_advance(upper(trim(p_code)));
  r := public.taq__room(p_code);
  select * into pl from public.taq_players where id = pl.id;
  select * into mine from public.taq_assignments
   where room_code = r.code and match_no = r.match_no and round_no = r.round_no
     and player_id = pl.id;

  -- توليد خيارات التخمين مرة واحدة لكل إجابة ومخمّن، بترتيب عشوائي خادمي
  -- العائد بنص الجولة بلا إسناد: لا خيارات ولا تخمين هالجولة
  if r.phase = 'guessing' and mine.player_id is not null then
    for a in
      select * from public.taq_assignments
       where room_code = r.code and match_no = r.match_no and round_no = r.round_no
         and answer is not null and player_id <> pl.id
    loop
      if not exists (select 1 from public.taq_guess_options
                      where room_code = r.code and match_no = r.match_no
                        and round_no = r.round_no and guesser_id = pl.id
                        and answer_key = a.answer_key) then
        select coalesce(jsonb_agg(jsonb_build_object('name', name, 'emoji', emoji)), '[]'::jsonb)
          into decoys from (
            select name, emoji from public.taq_characters
             where name in (select character from public.taq_assignments
                             where room_code = r.code and match_no = r.match_no
                               and round_no = r.round_no)
               and name <> a.character
               and name is distinct from mine.character
             order by random() limit 2) d;
        if jsonb_array_length(decoys) < 2 then
          select decoys || coalesce(jsonb_agg(jsonb_build_object('name', name, 'emoji', emoji)), '[]'::jsonb)
            into decoys from (
              select name, emoji from public.taq_characters
               where name <> a.character and name is distinct from mine.character
                 and name not in (select x->>'name' from jsonb_array_elements(decoys) x)
               order by random() limit (2 - jsonb_array_length(decoys))) e;
        end if;
        select jsonb_agg(o order by random()) into opts from (
          select jsonb_build_object('name', a.character,
            'emoji', (select emoji from public.taq_characters where name = a.character)) as o
          union all select value from jsonb_array_elements(decoys)) s;
        insert into public.taq_guess_options(room_code, match_no, round_no, guesser_id, answer_key, options)
        values (r.code, r.match_no, r.round_no, pl.id, a.answer_key, opts)
        on conflict do nothing;
      end if;
    end loop;
  end if;

  return jsonb_build_object(
    'code', r.code, 'phase', r.phase, 'pack', r.pack,
    'total_rounds', r.total_rounds, 'round_no', r.round_no, 'match_no', r.match_no,
    'question', case when r.phase = 'lobby' then null else r.question end,
    'deadline_ms', case when r.deadline is null then null
                        else floor(extract(epoch from r.deadline) * 1000)::bigint end,
    'server_now_ms', floor(extract(epoch from now()) * 1000)::bigint,
    'host_id', r.host_id, 'me_id', pl.id,
    'me_waiting', r.phase in ('writing','guessing','results') and mine.player_id is null,
    'results_auto_ms', case when r.phase = 'results' and r.results_since is not null
      then floor(extract(epoch from (r.results_since + interval '45 seconds')) * 1000)::bigint
      else null end,
    'results_players', case when r.phase in ('results','finished','ended')
      then coalesce(r.results_players_snapshot, '[]'::jsonb) else '[]'::jsonb end,
    'players', coalesce((select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'score', p.score, 'is_host', p.id = r.host_id,
        'online', p.last_seen_at >= now() - interval '15 seconds',
        'waiting', r.phase in ('writing','guessing','results') and not exists (
          select 1 from public.taq_assignments x
           where x.room_code = r.code and x.match_no = r.match_no
             and x.round_no = r.round_no and x.player_id = p.id),
        'answered', exists (select 1 from public.taq_assignments x
                             where x.room_code = r.code and x.match_no = r.match_no
                               and x.round_no = r.round_no and x.player_id = p.id
                               and (x.answer is not null or x.skipped)),
        'guessed', exists (select 1 from public.taq_assignments x
                            where x.room_code = r.code and x.match_no = r.match_no
                              and x.round_no = r.round_no and x.player_id = p.id
                              and x.guess_done)
      ) order by p.created_at, p.id)
      from public.taq_players p where p.room_code = r.code and p.active), '[]'::jsonb),
    'my_character', case when r.phase in ('writing','guessing') and mine.character is not null
      then (select jsonb_build_object('name', c.name, 'emoji', c.emoji, 'starters', c.starters)
              from public.taq_characters c where c.name = mine.character)
      else null end,
    'my_answer', mine.answer,
    'answers', case when r.phase = 'guessing' and mine.player_id is not null then coalesce((
      select jsonb_agg(jsonb_build_object(
        'key', x.answer_key, 'text', x.answer, 'options', o.options,
        'removed', case when pl.lifeline_match = r.match_no
                          and pl.lifeline_round = r.round_no
                          and pl.lifeline_answer_key = x.answer_key
                        then pl.lifeline_removed else null end
      ) order by x.sort_key)
      from public.taq_assignments x
      join public.taq_guess_options o
        on o.room_code = x.room_code and o.match_no = x.match_no
       and o.round_no = x.round_no and o.guesser_id = pl.id
       and o.answer_key = x.answer_key
      where x.room_code = r.code and x.match_no = r.match_no and x.round_no = r.round_no
        and x.answer is not null and x.player_id <> pl.id), '[]'::jsonb)
      else '[]'::jsonb end,
    'my_guesses', coalesce((select jsonb_agg(jsonb_build_object(
        'answer_key', answer_key, 'character', guessed_character))
      from public.taq_guesses
      where room_code = r.code and match_no = r.match_no and round_no = r.round_no
        and guesser_id = pl.id), '[]'::jsonb),
    'lifeline_used', coalesce(pl.lifeline_match = r.match_no
                              and pl.lifeline_round = r.round_no, false),
    'reveal', case when r.phase in ('results','finished','ended')
      then coalesce(r.reveal_snapshot, coalesce((
      select jsonb_agg(jsonb_build_object(
        'key', x.answer_key, 'text', x.answer,
        'author_name', (select name from public.taq_players where id = x.player_id),
        'character', x.character,
        'emoji', (select emoji from public.taq_characters where name = x.character),
        'correct_guessers', coalesce((select jsonb_agg(p2.name order by p2.created_at)
          from public.taq_guesses g join public.taq_players p2 on p2.id = g.guesser_id
          where g.room_code = r.code and g.match_no = r.match_no
            and g.round_no = r.round_no and g.answer_key = x.answer_key
            and g.guessed_character = x.character and p2.active), '[]'::jsonb),
        'total_guessers', (select count(*) from public.taq_players q
                            where q.room_code = r.code and q.active and q.id <> x.player_id),
        'author_bonus', (select count(*) from public.taq_players q
                          where q.room_code = r.code and q.active and q.id <> x.player_id) > 0
          and 2 * (select count(*) from public.taq_guesses g
                    join public.taq_players q on q.id = g.guesser_id and q.active
                   where g.room_code = r.code and g.match_no = r.match_no
                     and g.round_no = r.round_no and g.answer_key = x.answer_key
                     and g.guessed_character = x.character)
              >= (select count(*) from public.taq_players q
                   where q.room_code = r.code and q.active and q.id <> x.player_id)
      ) order by x.sort_key)
      from public.taq_assignments x
      where x.room_code = r.code and x.match_no = r.match_no and x.round_no = r.round_no
        and x.answer is not null), '[]'::jsonb))
      else '[]'::jsonb end,
    'round_points', case when r.phase in ('results','finished','ended')
      then coalesce(r.round_points_snapshot, coalesce((
      select jsonb_agg(jsonb_build_object('player_id', p.id, 'points',
        (select count(*) from public.taq_guesses g
           join public.taq_assignments x
             on x.room_code = g.room_code and x.match_no = g.match_no
            and x.round_no = g.round_no and x.answer_key = g.answer_key
          where g.room_code = r.code and g.match_no = r.match_no and g.round_no = r.round_no
            and g.guesser_id = p.id and x.player_id <> p.id
            and g.guessed_character = x.character)
        + case when exists (
            select 1 from public.taq_assignments x
             where x.room_code = r.code and x.match_no = r.match_no
               and x.round_no = r.round_no and x.player_id = p.id and x.answer is not null
               and (select count(*) from public.taq_players q
                     where q.room_code = r.code and q.active and q.id <> p.id) > 0
               and 2 * (select count(*) from public.taq_guesses g
                         join public.taq_players q on q.id = g.guesser_id and q.active
                        where g.room_code = r.code and g.match_no = r.match_no
                          and g.round_no = r.round_no and g.answer_key = x.answer_key
                          and g.guessed_character = x.character)
                   >= (select count(*) from public.taq_players q
                        where q.room_code = r.code and q.active and q.id <> p.id))
          then 2 else 0 end
      ) order by p.created_at, p.id)
      from public.taq_players p where p.room_code = r.code and p.active), '[]'::jsonb))
      else '[]'::jsonb end
  );
end $$;

-- صلاحيات التنفيذ: RPC فقط، والدوال الداخلية محجوبة عن العميل
revoke all on function public.taq__norm(text), public.taq__code(),
  public.taq__auth(text, uuid, text), public.taq__room(text),
  public.taq__ensure_host(text), public.taq__finish_guessing(text),
  public.taq__maybe_advance(text, boolean), public.taq__setup_round(text, int),
  public.taq__depart(text, uuid) from anon, authenticated, public;

grant execute on function
  public.taq_create_room(text, text, int, text, text),
  public.taq_join_room(text, text, text, text),
  public.taq_update_settings(text, uuid, text, text, int),
  public.taq_start(text, uuid, text),
  public.taq_submit_answer(text, uuid, text, text),
  public.taq_use_lifeline(text, uuid, text, text),
  public.taq_submit_guesses(text, uuid, text, jsonb),
  public.taq_advance(text, uuid, text),
  public.taq_rematch(text, uuid, text),
  public.taq_leave(text, uuid, text),
  public.taq_host_player_action(text, uuid, text, uuid, text),
  public.taq_get_state(text, uuid, text)
to anon, authenticated;
