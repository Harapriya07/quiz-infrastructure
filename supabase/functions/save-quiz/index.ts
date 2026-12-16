import { createClient } from "@supabase/supabase-js";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return Response.json(
      { error: "Method not allowed" },
      { status: 405, headers: corsHeaders },
    );
  }

  let createdQuizId: string | null = null;

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

    const authHeader = req.headers.get("Authorization");

    if (!authHeader) {
      return Response.json(
        { error: "Authorization required" },
        { status: 401, headers: corsHeaders },
      );
    }

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
      auth: { persistSession: false },
    });

    const {
      data: { user },
      error: authError,
    } = await userClient.auth.getUser();

    if (authError || !user) {
      return Response.json(
        { error: "Invalid authentication" },
        { status: 401, headers: corsHeaders },
      );
    }
    const { data: profile, error: profileError } = await userClient
  .from("user_profiles")
  .select("role")
  .eq("user_id", user.id)
  .single();

if (profileError) {
  console.error("Role lookup failed:", profileError);

  return Response.json(
    { error: "Unable to verify account permissions" },
    { status: 500, headers: corsHeaders },
  );
}

if (profile.role !== "creator") {
  return Response.json(
    { error: "Only quiz creators can perform this action" },
    { status: 403, headers: corsHeaders },
  );
}
    const body = await req.json();

    const title =
      typeof body.title === "string" ? body.title.trim() : "";

    const description =
      typeof body.description === "string"
        ? body.description.trim()
        : null;

    const questions = body.questions;

    if (
      !title ||
      !Array.isArray(questions) ||
      questions.length === 0
    ) {
      return Response.json(
        { error: "A title and at least one question are required" },
        { status: 400, headers: corsHeaders },
      );
    }

    for (const question of questions) {
      if (
        typeof question.text !== "string" ||
        !question.text.trim() ||
        !Array.isArray(question.options) ||
        question.options.length < 2
      ) {
        return Response.json(
          { error: "Each question needs text and at least two options" },
          { status: 400, headers: corsHeaders },
        );
      }

      if (
        question.options.some(
          (option: { text?: unknown }) =>
            typeof option.text !== "string" || !option.text.trim(),
        )
      ) {
        return Response.json(
          { error: "Every option must contain non-empty text" },
          { status: 400, headers: corsHeaders },
        );
      }

      const correctCount = question.options.filter(
        (option: { isCorrect?: unknown }) =>
          option.isCorrect === true,
      ).length;

      if (correctCount !== 1) {
        return Response.json(
          { error: "Each question must have exactly one correct answer" },
          { status: 400, headers: corsHeaders },
        );
      }
    }

    const adminClient = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false },
    });

    // Create the draft quiz.
    const { data: quiz, error: quizError } = await adminClient
      .from("quizzes")
      .insert({
        owner_id: user.id,
        title,
        description,
        status: "draft",
      })
      .select("id")
      .single();

    if (quizError) throw quizError;

    createdQuizId = quiz.id;

    // Save questions, options and private answer keys.
    for (let i = 0; i < questions.length; i++) {
      const question = questions[i];

      const { data: savedQuestion, error: questionError } =
        await adminClient
          .from("quiz_questions")
          .insert({
            quiz_id: quiz.id,
            question_text: question.text.trim(),
            position: i + 1,
            points: 1,
          })
          .select("id")
          .single();

      if (questionError) throw questionError;

      const optionsToInsert = question.options.map(
        (option: { text: string }, index: number) => ({
          question_id: savedQuestion.id,
          option_text: option.text.trim(),
          position: index + 1,
        }),
      );

      const { data: savedOptions, error: optionsError } =
        await adminClient
          .from("quiz_options")
          .insert(optionsToInsert)
          .select("id");

      if (optionsError || !savedOptions) {
        throw optionsError ?? new Error("Could not save options");
      }

      const correctIndex = question.options.findIndex(
        (option: { isCorrect: boolean }) => option.isCorrect === true,
      );

      const { error: answerError } = await adminClient
        .from("quiz_answer_keys")
        .insert({
          question_id: savedQuestion.id,
          correct_option_id: savedOptions[correctIndex].id,
        });

      if (answerError) throw answerError;
    }

    return Response.json(
      {
        message: "Draft quiz created successfully",
        quizId: quiz.id,
        status: "draft",
      },
      { status: 201, headers: corsHeaders },
    );
  } catch (error) {
    console.error("save-quiz error:", error);

    // Remove a partially created quiz and its dependent rows.
    if (createdQuizId) {
      const cleanupClient = createClient(
        Deno.env.get("SUPABASE_URL")!,
        Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
        { auth: { persistSession: false } },
      );

      const { error: cleanupError } = await cleanupClient
        .from("quizzes")
        .delete()
        .eq("id", createdQuizId);

      if (cleanupError) {
        console.error("Quiz cleanup failed:", cleanupError);
      }
    }

    return Response.json(
      { error: "Unable to save quiz" },
      { status: 500, headers: corsHeaders },
    );
  }
});