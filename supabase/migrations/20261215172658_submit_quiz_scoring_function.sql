
CREATE OR REPLACE FUNCTION public.submit_quiz_attempt(
    p_attempt_id UUID,
    p_user_id UUID,
    p_answers JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_attempt RECORD;
    v_result RECORD;
    v_answer JSONB;
    v_question_id UUID;
    v_option_id UUID;
    v_total_questions INTEGER;
    v_answer_count INTEGER;
    v_correct_count INTEGER := 0;
    v_score_percent NUMERIC(5,2);
BEGIN
    -- Validate the request.
    IF p_attempt_id IS NULL
       OR p_user_id IS NULL
       OR jsonb_typeof(p_answers) <> 'array'
       OR jsonb_array_length(p_answers) = 0 THEN
        RAISE EXCEPTION 'Invalid submission payload';
    END IF;

    -- Lock the attempt to prevent concurrent submissions.
    SELECT id, quiz_id, user_id, status
    INTO v_attempt
    FROM public.quiz_attempts
    WHERE id = p_attempt_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Attempt not found';
    END IF;

    IF v_attempt.user_id <> p_user_id THEN
        RAISE EXCEPTION 'You do not own this attempt';
    END IF;

    -- Return the existing result for an already submitted attempt.
    IF v_attempt.status = 'submitted' THEN
        SELECT *
        INTO v_result
        FROM public.quiz_results
        WHERE attempt_id = p_attempt_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Submitted attempt has no result';
        END IF;

        RETURN jsonb_build_object(
            'message', 'Attempt was already submitted',
            'resultId', v_result.id,
            'totalQuestions', v_result.total_questions,
            'correctAnswers', v_result.correct_answers,
            'scorePercent', v_result.score_percent
        );
    END IF;

    IF v_attempt.status <> 'in_progress' THEN
        RAISE EXCEPTION 'This attempt cannot be submitted';
    END IF;

    -- Get the total number of questions.
    SELECT COUNT(*)::INTEGER
    INTO v_total_questions
    FROM public.quiz_questions
    WHERE quiz_id = v_attempt.quiz_id;

    v_answer_count := jsonb_array_length(p_answers);

    -- Require exactly one answer per question.
    IF v_total_questions = 0 OR v_answer_count <> v_total_questions THEN
        RAISE EXCEPTION 'Submit an answer for every question';
    END IF;

    -- Reject duplicate question IDs.
    IF (
        SELECT COUNT(DISTINCT item->>'questionId')
        FROM jsonb_array_elements(p_answers) AS item
    ) <> v_answer_count THEN
        RAISE EXCEPTION 'Duplicate question answers are not allowed';
    END IF;

    -- Validate every question and selected option.
    FOR v_answer IN
        SELECT value FROM jsonb_array_elements(p_answers)
    LOOP
        IF jsonb_typeof(v_answer) <> 'object'
           OR NOT (v_answer ? 'questionId')
           OR NOT (v_answer ? 'selectedOptionId')
           OR (v_answer->>'questionId') !~*
              '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           OR (v_answer->>'selectedOptionId') !~*
              '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        THEN
            RAISE EXCEPTION 'Invalid answer format';
        END IF;

        v_question_id := (v_answer->>'questionId')::UUID;
        v_option_id := (v_answer->>'selectedOptionId')::UUID;

        IF NOT EXISTS (
            SELECT 1
            FROM public.quiz_questions
            WHERE id = v_question_id
              AND quiz_id = v_attempt.quiz_id
        ) THEN
            RAISE EXCEPTION 'Question does not belong to this quiz';
        END IF;

        IF NOT EXISTS (
            SELECT 1
            FROM public.quiz_options
            WHERE id = v_option_id
              AND question_id = v_question_id
        ) THEN
            RAISE EXCEPTION 'Selected option does not belong to this question';
        END IF;

        -- Calculate the score using private answer keys.
        IF EXISTS (
            SELECT 1
            FROM public.quiz_answer_keys
            WHERE question_id = v_question_id
              AND correct_option_id = v_option_id
        ) THEN
            v_correct_count := v_correct_count + 1;
        END IF;
    END LOOP;

    -- POC scoring: one point per question.
    v_score_percent := ROUND(
        (v_correct_count::NUMERIC / v_total_questions) * 100,
        2
    );

    -- Save submitted answers.
    FOR v_answer IN
        SELECT value FROM jsonb_array_elements(p_answers)
    LOOP
        INSERT INTO public.quiz_attempt_answers (
            attempt_id,
            quiz_id,
            user_id,
            question_id,
            selected_option_id
        )
        VALUES (
            p_attempt_id,
            v_attempt.quiz_id,
            p_user_id,
            (v_answer->>'questionId')::UUID,
            (v_answer->>'selectedOptionId')::UUID
        );
    END LOOP;

    -- Mark the attempt as submitted.
    UPDATE public.quiz_attempts
    SET status = 'submitted',
        submitted_at = NOW()
    WHERE id = p_attempt_id;

    -- Store the final result.
    INSERT INTO public.quiz_results (
        attempt_id,
        quiz_id,
        user_id,
        total_questions,
        correct_answers,
        score_percent
    )
    VALUES (
        p_attempt_id,
        v_attempt.quiz_id,
        p_user_id,
        v_total_questions,
        v_correct_count,
        v_score_percent
    )
    RETURNING * INTO v_result;

    RETURN jsonb_build_object(
        'message', 'Quiz submitted successfully',
        'resultId', v_result.id,
        'totalQuestions', v_total_questions,
        'correctAnswers', v_correct_count,
        'scorePercent', v_score_percent
    );
END;
$$;

-- Only the trusted Edge Function service role can execute this function.
REVOKE ALL ON FUNCTION public.submit_quiz_attempt(UUID, UUID, JSONB)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.submit_quiz_attempt(UUID, UUID, JSONB)
TO service_role;
