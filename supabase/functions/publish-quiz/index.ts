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

    // Verify the caller's identity using their JWT.
    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
      auth: { persistSession: false },
    });

    const { data: { user }, error: authError } =
      await userClient.auth.getUser();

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

    const { quizId } = await req.json();

    if (!quizId || typeof quizId !== "string") {
      return Response.json(
        { error: "A valid quizId is required" },
        { status: 400, headers: corsHeaders },
      );
    }

    // Elevated access is used only after verifying the caller.
    const adminClient = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false },
    });

    const { data: quiz, error: quizError } = await adminClient
      .from("quizzes")
      .select("id, owner_id, status")
      .eq("id", quizId)
      .maybeSingle();

    if (quizError || !quiz) {
      return Response.json(
        { error: "Quiz not found" },
        { status: 404, headers: corsHeaders },
      );
    }

    if (quiz.owner_id !== user.id) {
      return Response.json(
        { error: "You do not own this quiz" },
        { status: 403, headers: corsHeaders },
      );
    }

    if (quiz.status !== "draft") {
      return Response.json(
        { error: "Only draft quizzes can be published" },
        { status: 409, headers: corsHeaders },
      );
    }

    const { count, error: questionError } = await adminClient
      .from("quiz_questions")
      .select("id", { count: "exact", head: true })
      .eq("quiz_id", quizId);

    if (questionError || !count || count < 1) {
      return Response.json(
        { error: "A quiz must contain at least one question" },
        { status: 400, headers: corsHeaders },
      );
    }

    const { data: questions, error: validationError } = await adminClient
      .from("quiz_questions")
      .select("id, quiz_options(id), quiz_answer_keys(question_id)")
      .eq("quiz_id", quizId);

    if (validationError || !questions) {
      throw validationError ?? new Error("Could not validate quiz");
    }

   const invalidQuestion = questions.some((question: {
  id: string;
  quiz_options: { id: string }[] | null;
  quiz_answer_keys:
    | { question_id: string }
    | { question_id: string }[]
    | null;
}) => {
  const hasEnoughOptions =
    Array.isArray(question.quiz_options) &&
    question.quiz_options.length >= 2;

  const hasExactlyOneAnswerKey = Array.isArray(
    question.quiz_answer_keys,
  )
    ? question.quiz_answer_keys.length === 1
    : Boolean(question.quiz_answer_keys?.question_id);

  return !hasEnoughOptions || !hasExactlyOneAnswerKey;
});

    if (invalidQuestion) {
      return Response.json(
        {
          error:
            "Every question needs at least two options and exactly one correct answer",
        },
        { status: 400, headers: corsHeaders },
      );
    }

    const { error: publishError } = await adminClient
      .from("quizzes")
      .update({
        status: "published",
        published_at: new Date().toISOString(),
      })
      .eq("id", quizId)
      .eq("owner_id", user.id)
      .eq("status", "draft");

    if (publishError) throw publishError;

    return Response.json(
      { message: "Quiz published successfully", quizId },
      { status: 200, headers: corsHeaders },
    );
  } catch (error) {
    console.error("publish-quiz error:", error);

    return Response.json(
      { error: "Unable to publish quiz" },
      { status: 500, headers: corsHeaders },
    );
  }
});
