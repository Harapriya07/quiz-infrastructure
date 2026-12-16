
-- 1. QUIZZES

CREATE TABLE public.quizzes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
    title TEXT NOT NULL CHECK (length(trim(title)) > 0),
    description TEXT,
    status TEXT NOT NULL DEFAULT 'draft'
        CHECK (status IN ('draft', 'published', 'archived')),
    published_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (id, owner_id)
);

-- 2. QUESTIONS

CREATE TABLE public.quiz_questions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    quiz_id UUID NOT NULL REFERENCES public.quizzes(id) ON DELETE CASCADE,
    question_text TEXT NOT NULL CHECK (length(trim(question_text)) > 0),
    position INTEGER NOT NULL CHECK (position > 0),
    points INTEGER NOT NULL DEFAULT 1 CHECK (points > 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (quiz_id, position),
    UNIQUE (id, quiz_id)
);

-- 3. OPTIONS

CREATE TABLE public.quiz_options (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    question_id UUID NOT NULL
        REFERENCES public.quiz_questions(id) ON DELETE CASCADE,
    option_text TEXT NOT NULL CHECK (length(trim(option_text)) > 0),
    position INTEGER NOT NULL CHECK (position > 0),
    UNIQUE (question_id, position),
    UNIQUE (id, question_id)
);

-- 4. PRIVATE ANSWER KEYS

CREATE TABLE public.quiz_answer_keys (
    question_id UUID PRIMARY KEY
        REFERENCES public.quiz_questions(id) ON DELETE CASCADE,
    correct_option_id UUID NOT NULL,
    FOREIGN KEY (correct_option_id, question_id)
        REFERENCES public.quiz_options(id, question_id)
        ON DELETE CASCADE
);

-- 5. QUIZ ATTEMPTS

CREATE TABLE public.quiz_attempts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    quiz_id UUID NOT NULL REFERENCES public.quizzes(id) ON DELETE RESTRICT,
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
    status TEXT NOT NULL DEFAULT 'in_progress'
        CHECK (status IN ('in_progress', 'submitted', 'abandoned')),
    started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    submitted_at TIMESTAMPTZ,
    UNIQUE (id, quiz_id, user_id)
);

-- 6. SUBMITTED ANSWERS

CREATE TABLE public.quiz_attempt_answers (
    attempt_id UUID NOT NULL,
    quiz_id UUID NOT NULL,
    user_id UUID NOT NULL,
    question_id UUID NOT NULL,
    selected_option_id UUID,
    answered_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    PRIMARY KEY (attempt_id, question_id),

    FOREIGN KEY (attempt_id, quiz_id, user_id)
        REFERENCES public.quiz_attempts(id, quiz_id, user_id)
        ON DELETE CASCADE,

    FOREIGN KEY (question_id, quiz_id)
        REFERENCES public.quiz_questions(id, quiz_id)
        ON DELETE RESTRICT,

    FOREIGN KEY (selected_option_id, question_id)
        REFERENCES public.quiz_options(id, question_id)
        ON DELETE RESTRICT
);

-- 7. RESULTS

CREATE TABLE public.quiz_results (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    attempt_id UUID NOT NULL UNIQUE,
    quiz_id UUID NOT NULL,
    user_id UUID NOT NULL,
    total_questions INTEGER NOT NULL CHECK (total_questions >= 0),
    correct_answers INTEGER NOT NULL CHECK (
        correct_answers >= 0 AND correct_answers <= total_questions
    ),
    score_percent NUMERIC(5,2) NOT NULL CHECK (
        score_percent >= 0 AND score_percent <= 100
    ),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    FOREIGN KEY (attempt_id, quiz_id, user_id)
        REFERENCES public.quiz_attempts(id, quiz_id, user_id)
        ON DELETE RESTRICT
);

-- 8. INDEXES

CREATE INDEX idx_quizzes_owner
    ON public.quizzes(owner_id);

CREATE INDEX idx_quizzes_published
    ON public.quizzes(status)
    WHERE status = 'published';

CREATE INDEX idx_questions_quiz
    ON public.quiz_questions(quiz_id);

CREATE INDEX idx_options_question
    ON public.quiz_options(question_id);

CREATE INDEX idx_attempts_user
    ON public.quiz_attempts(user_id);

CREATE INDEX idx_attempts_quiz
    ON public.quiz_attempts(quiz_id);

CREATE INDEX idx_answers_attempt
    ON public.quiz_attempt_answers(attempt_id);

CREATE INDEX idx_results_user
    ON public.quiz_results(user_id);

-- 9. UPDATED_AT TRIGGER

CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$$;

CREATE TRIGGER quizzes_updated_at
BEFORE UPDATE ON public.quizzes
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

-- 10. PREVENT DIRECT PUBLICATION

CREATE OR REPLACE FUNCTION public.guard_quiz_publication()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.status IS DISTINCT FROM OLD.status
       OR NEW.published_at IS DISTINCT FROM OLD.published_at THEN

        IF (SELECT auth.role()) IS DISTINCT FROM 'service_role' THEN
            RAISE EXCEPTION
                'Quiz publication must be performed through the server';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER quiz_publication_guard
BEFORE UPDATE ON public.quizzes
FOR EACH ROW
EXECUTE FUNCTION public.guard_quiz_publication();


-- 11. ENABLE ROW LEVEL SECURITY


ALTER TABLE public.quizzes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quiz_questions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quiz_options ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quiz_answer_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quiz_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quiz_attempt_answers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quiz_results ENABLE ROW LEVEL SECURITY;

-- 12. QUIZ POLICIES

CREATE POLICY "Users can view published quizzes or their own"
ON public.quizzes
FOR SELECT
TO authenticated
USING (
    status = 'published'
    OR owner_id = (SELECT auth.uid())
);

CREATE POLICY "Users can create their own draft quizzes"
ON public.quizzes
FOR INSERT
TO authenticated
WITH CHECK (
    owner_id = (SELECT auth.uid())
    AND status = 'draft'
);

CREATE POLICY "Owners can update their draft quizzes"
ON public.quizzes
FOR UPDATE
TO authenticated
USING (
    owner_id = (SELECT auth.uid())
    AND status = 'draft'
)
WITH CHECK (
    owner_id = (SELECT auth.uid())
    AND status = 'draft'
);

CREATE POLICY "Owners can delete their draft quizzes"
ON public.quizzes
FOR DELETE
TO authenticated
USING (
    owner_id = (SELECT auth.uid())
    AND status = 'draft'
);


-- 13. QUESTION POLICIES

CREATE POLICY "Users can view questions of accessible quizzes"
ON public.quiz_questions
FOR SELECT
TO authenticated
USING (
    EXISTS (
        SELECT 1
        FROM public.quizzes q
        WHERE q.id = quiz_id
        AND (
            q.status = 'published'
            OR q.owner_id = (SELECT auth.uid())
        )
    )
);

CREATE POLICY "Owners can add questions to draft quizzes"
ON public.quiz_questions
FOR INSERT
TO authenticated
WITH CHECK (
    EXISTS (
        SELECT 1
        FROM public.quizzes q
        WHERE q.id = quiz_id
        AND q.owner_id = (SELECT auth.uid())
        AND q.status = 'draft'
    )
);

CREATE POLICY "Owners can update questions in draft quizzes"
ON public.quiz_questions
FOR UPDATE
TO authenticated
USING (
    EXISTS (
        SELECT 1 FROM public.quizzes q
        WHERE q.id = quiz_id
        AND q.owner_id = (SELECT auth.uid())
        AND q.status = 'draft'
    )
)
WITH CHECK (
    EXISTS (
        SELECT 1 FROM public.quizzes q
        WHERE q.id = quiz_id
        AND q.owner_id = (SELECT auth.uid())
        AND q.status = 'draft'
    )
);

CREATE POLICY "Owners can delete questions in draft quizzes"
ON public.quiz_questions
FOR DELETE
TO authenticated
USING (
    EXISTS (
        SELECT 1 FROM public.quizzes q
        WHERE q.id = quiz_id
        AND q.owner_id = (SELECT auth.uid())
        AND q.status = 'draft'
    )
);

-- 14. OPTION POLICIES

CREATE POLICY "Users can view options of accessible quizzes"
ON public.quiz_options
FOR SELECT
TO authenticated
USING (
    EXISTS (
        SELECT 1
        FROM public.quiz_questions question
        JOIN public.quizzes quiz ON quiz.id = question.quiz_id
        WHERE question.id = question_id
        AND (
            quiz.status = 'published'
            OR quiz.owner_id = (SELECT auth.uid())
        )
    )
);

CREATE POLICY "Owners can add options to draft quizzes"
ON public.quiz_options
FOR INSERT
TO authenticated
WITH CHECK (
    EXISTS (
        SELECT 1
        FROM public.quiz_questions question
        JOIN public.quizzes quiz ON quiz.id = question.quiz_id
        WHERE question.id = question_id
        AND quiz.owner_id = (SELECT auth.uid())
        AND quiz.status = 'draft'
    )
);

CREATE POLICY "Owners can update options in draft quizzes"
ON public.quiz_options
FOR UPDATE
TO authenticated
USING (
    EXISTS (
        SELECT 1
        FROM public.quiz_questions question
        JOIN public.quizzes quiz ON quiz.id = question.quiz_id
        WHERE question.id = question_id
        AND quiz.owner_id = (SELECT auth.uid())
        AND quiz.status = 'draft'
    )
)
WITH CHECK (
    EXISTS (
        SELECT 1
        FROM public.quiz_questions question
        JOIN public.quizzes quiz ON quiz.id = question.quiz_id
        WHERE question.id = question_id
        AND quiz.owner_id = (SELECT auth.uid())
        AND quiz.status = 'draft'
    )
);

CREATE POLICY "Owners can delete options in draft quizzes"
ON public.quiz_options
FOR DELETE
TO authenticated
USING (
    EXISTS (
        SELECT 1
        FROM public.quiz_questions question
        JOIN public.quizzes quiz ON quiz.id = question.quiz_id
        WHERE question.id = question_id
        AND quiz.owner_id = (SELECT auth.uid())
        AND quiz.status = 'draft'
    )
);

-- 15. ATTEMPT POLICIES

CREATE POLICY "Users can view their own attempts"
ON public.quiz_attempts
FOR SELECT
TO authenticated
USING (user_id = (SELECT auth.uid()));

CREATE POLICY "Users can start attempts on published quizzes"
ON public.quiz_attempts
FOR INSERT
TO authenticated
WITH CHECK (
    user_id = (SELECT auth.uid())
    AND status = 'in_progress'
    AND EXISTS (
        SELECT 1
        FROM public.quizzes q
        WHERE q.id = quiz_id
        AND q.status = 'published'
    )
);

-- No authenticated UPDATE policy.
-- Submission and status changes are handled by Edge Functions.

-- 16. ANSWER POLICIES

CREATE POLICY "Users can view their own submitted answers"
ON public.quiz_attempt_answers
FOR SELECT
TO authenticated
USING (
    user_id = (SELECT auth.uid())
);

-- No authenticated INSERT, UPDATE or DELETE policies.
-- Edge Functions write submitted answers.

-- 17. RESULT POLICIES

CREATE POLICY "Users can view their own results"
ON public.quiz_results
FOR SELECT
TO authenticated
USING (
    user_id = (SELECT auth.uid())
);

-- No authenticated INSERT, UPDATE or DELETE policies.
-- Edge Functions calculate and store results.

-- 18. ANSWER KEY SECURITY

-- RLS is enabled, and intentionally no authenticated
-- policies are created for quiz_answer_keys.
-- Only trusted server-side operations should access it.

-- 19. EXPLICIT DATABASE PRIVILEGES

GRANT USAGE ON SCHEMA public TO authenticated, service_role;

-- Quiz management: authenticated owners can manage their own
-- draft quizzes. RLS policies enforce ownership and draft status.
GRANT SELECT, INSERT, UPDATE, DELETE
ON public.quizzes
TO authenticated;

GRANT SELECT, INSERT, UPDATE, DELETE
ON public.quiz_questions, public.quiz_options
TO authenticated;

-- Learners can start attempts and read their own attempts.
GRANT SELECT, INSERT
ON public.quiz_attempts
TO authenticated;

-- Learners can only read their own submitted answers and results.
GRANT SELECT
ON public.quiz_attempt_answers, public.quiz_results
TO authenticated;

-- Correct answer keys must never be accessible to client roles.
REVOKE ALL PRIVILEGES
ON public.quiz_answer_keys
FROM anon, authenticated;

-- Client roles must not write submitted answers or results.
REVOKE INSERT, UPDATE, DELETE
ON public.quiz_attempt_answers, public.quiz_results
FROM anon, authenticated;

-- Trusted server-side operations use the service role.
GRANT ALL PRIVILEGES
ON public.quizzes,
   public.quiz_questions,
   public.quiz_options,
   public.quiz_answer_keys,
   public.quiz_attempts,
   public.quiz_attempt_answers,
   public.quiz_results
TO service_role;

