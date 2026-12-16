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

    // Verify the user's identity.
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

    // Read the submission payload.
    const body = await req.json();
    const { attemptId, answers } = body;

    if (
      typeof attemptId !== "string" ||
      !Array.isArray(answers) ||
      answers.length === 0
    ) {
      return Response.json(
        { error: "A valid attemptId and answers array are required" },
        { status: 400, headers: corsHeaders },
      );
    }

    const validAnswers = answers.every(
      (answer: {
        questionId?: unknown;
        selectedOptionId?: unknown;
      }) =>
        typeof answer.questionId === "string" &&
        typeof answer.selectedOptionId === "string",
    );

    if (!validAnswers) {
      return Response.json(
        { error: "Every answer must contain questionId and selectedOptionId" },
        { status: 400, headers: corsHeaders },
      );
    }

    // Use elevated access only after verifying the user's JWT.
    const adminClient = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false },
    });

    // The database function validates and scores the submission atomically.
    const { data, error } = await adminClient.rpc(
      "submit_quiz_attempt",
      {
        p_attempt_id: attemptId,
        p_user_id: user.id,
        p_answers: answers,
      },
    );

    if (error) {
      console.error("Submission RPC error:", error);

      return Response.json(
        { error: "Unable to submit quiz. Check the attempt and answers." },
        { status: 400, headers: corsHeaders },
      );
    }

    return Response.json(data, {
      status: 200,
      headers: corsHeaders,
    });
  } catch (error) {
    console.error("submit-quiz error:", error);

    return Response.json(
      { error: "Unable to process quiz submission" },
      { status: 500, headers: corsHeaders },
    );
  }
});