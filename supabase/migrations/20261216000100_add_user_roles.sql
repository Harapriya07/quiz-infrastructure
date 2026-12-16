
-- 1. Create one profile per authenticated user.
CREATE TABLE public.user_profiles (
  user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  role TEXT NOT NULL DEFAULT 'student'
    CHECK (role IN ('creator', 'student')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.user_profiles ENABLE ROW LEVEL SECURITY;

-- Users can only read their own profile.
CREATE POLICY "Users can read own profile"
ON public.user_profiles
FOR SELECT
TO authenticated
USING (user_id = (SELECT auth.uid()));

GRANT SELECT ON public.user_profiles TO authenticated;
GRANT ALL ON public.user_profiles TO service_role;

-- 2. Trusted role lookup for RLS policies.
CREATE OR REPLACE FUNCTION public.current_app_role()
RETURNS TEXT
LANGUAGE SQL
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT role
  FROM public.user_profiles
  WHERE user_id = (SELECT auth.uid())
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.current_app_role() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.current_app_role()
TO authenticated, service_role;

-- 3. Automatically assign student role to new accounts.
CREATE OR REPLACE FUNCTION public.handle_new_user_profile()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  INSERT INTO public.user_profiles (user_id, role)
  VALUES (NEW.id, 'student')
  ON CONFLICT (user_id) DO NOTHING;

  RETURN NEW;
END;
$$;

CREATE TRIGGER on_auth_user_created_profile
AFTER INSERT ON auth.users
FOR EACH ROW
EXECUTE FUNCTION public.handle_new_user_profile();

-- 4. Backfill accounts that already exist.
INSERT INTO public.user_profiles (user_id, role)
SELECT id, 'student'
FROM auth.users
ON CONFLICT (user_id) DO NOTHING;

-- 5. Only creators can create quizzes.
DROP POLICY IF EXISTS "Users can create their own draft quizzes"
ON public.quizzes;

CREATE POLICY "Creators can create their own draft quizzes"
ON public.quizzes
FOR INSERT
TO authenticated
WITH CHECK (
  owner_id = (SELECT auth.uid())
  AND status = 'draft'
  AND (SELECT public.current_app_role()) = 'creator'
);

-- Only creators can edit their own drafts.
DROP POLICY IF EXISTS "Owners can update their draft quizzes"
ON public.quizzes;

CREATE POLICY "Creators can update their draft quizzes"
ON public.quizzes
FOR UPDATE
TO authenticated
USING (
  owner_id = (SELECT auth.uid())
  AND status = 'draft'
  AND (SELECT public.current_app_role()) = 'creator'
)
WITH CHECK (
  owner_id = (SELECT auth.uid())
  AND status = 'draft'
  AND (SELECT public.current_app_role()) = 'creator'
);

-- Only creators can delete their own drafts.
DROP POLICY IF EXISTS "Owners can delete their draft quizzes"
ON public.quizzes;

CREATE POLICY "Creators can delete their draft quizzes"
ON public.quizzes
FOR DELETE
TO authenticated
USING (
  owner_id = (SELECT auth.uid())
  AND status = 'draft'
  AND (SELECT public.current_app_role()) = 'creator'
);

-- 6. Only creators can add questions to their own draft quizzes.
DROP POLICY IF EXISTS "Owners can add questions to draft quizzes"
ON public.quiz_questions;

CREATE POLICY "Creators can add questions to draft quizzes"
ON public.quiz_questions
FOR INSERT
TO authenticated
WITH CHECK (
  (SELECT public.current_app_role()) = 'creator'
  AND EXISTS (
    SELECT 1
    FROM public.quizzes q
    WHERE q.id = quiz_id
      AND q.owner_id = (SELECT auth.uid())
      AND q.status = 'draft'
  )
);

DROP POLICY IF EXISTS "Owners can update questions in draft quizzes"
ON public.quiz_questions;

CREATE POLICY "Creators can update questions in draft quizzes"
ON public.quiz_questions
FOR UPDATE
TO authenticated
USING (
  (SELECT public.current_app_role()) = 'creator'
  AND EXISTS (
    SELECT 1
    FROM public.quizzes q
    WHERE q.id = quiz_id
      AND q.owner_id = (SELECT auth.uid())
      AND q.status = 'draft'
  )
)
WITH CHECK (
  (SELECT public.current_app_role()) = 'creator'
  AND EXISTS (
    SELECT 1
    FROM public.quizzes q
    WHERE q.id = quiz_id
      AND q.owner_id = (SELECT auth.uid())
      AND q.status = 'draft'
  )
);

DROP POLICY IF EXISTS "Owners can delete questions in draft quizzes"
ON public.quiz_questions;

CREATE POLICY "Creators can delete questions in draft quizzes"
ON public.quiz_questions
FOR DELETE
TO authenticated
USING (
  (SELECT public.current_app_role()) = 'creator'
  AND EXISTS (
    SELECT 1
    FROM public.quizzes q
    WHERE q.id = quiz_id
      AND q.owner_id = (SELECT auth.uid())
      AND q.status = 'draft'
  )
);

-- 7. Only creators can add, update or delete options.
DROP POLICY IF EXISTS "Owners can add options to draft quizzes"
ON public.quiz_options;

CREATE POLICY "Creators can add options to draft quizzes"
ON public.quiz_options
FOR INSERT
TO authenticated
WITH CHECK (
  (SELECT public.current_app_role()) = 'creator'
  AND EXISTS (
    SELECT 1
    FROM public.quiz_questions question
    JOIN public.quizzes quiz ON quiz.id = question.quiz_id
    WHERE question.id = question_id
      AND quiz.owner_id = (SELECT auth.uid())
      AND quiz.status = 'draft'
  )
);

DROP POLICY IF EXISTS "Owners can update options in draft quizzes"
ON public.quiz_options;

CREATE POLICY "Creators can update options in draft quizzes"
ON public.quiz_options
FOR UPDATE
TO authenticated
USING (
  (SELECT public.current_app_role()) = 'creator'
  AND EXISTS (
    SELECT 1
    FROM public.quiz_questions question
    JOIN public.quizzes quiz ON quiz.id = question.quiz_id
    WHERE question.id = question_id
      AND quiz.owner_id = (SELECT auth.uid())
      AND quiz.status = 'draft'
  )
)
WITH CHECK (
  (SELECT public.current_app_role()) = 'creator'
  AND EXISTS (
    SELECT 1
    FROM public.quiz_questions question
    JOIN public.quizzes quiz ON quiz.id = question.quiz_id
    WHERE question.id = question_id
      AND quiz.owner_id = (SELECT auth.uid())
      AND quiz.status = 'draft'
  )
);

DROP POLICY IF EXISTS "Owners can delete options in draft quizzes"
ON public.quiz_options;

CREATE POLICY "Creators can delete options in draft quizzes"
ON public.quiz_options
FOR DELETE
TO authenticated
USING (
  (SELECT public.current_app_role()) = 'creator'
  AND EXISTS (
    SELECT 1
    FROM public.quiz_questions question
    JOIN public.quizzes quiz ON quiz.id = question.quiz_id
    WHERE question.id = question_id
      AND quiz.owner_id = (SELECT auth.uid())
      AND quiz.status = 'draft'
  )
);
