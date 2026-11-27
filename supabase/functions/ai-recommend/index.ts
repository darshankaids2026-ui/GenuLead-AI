// Supabase Edge Function: ai-recommend
// Takes summarised sensor metrics from the website and returns movement advice.
// The AI key is stored as a Supabase secret, never in the website.
//
// Secrets (Edge Functions -> Secrets), set ONE of:
//   ANTHROPIC_API_KEY   (Claude)  optional ANTHROPIC_MODEL, default claude-haiku-5-5
//   OPENAI_API_KEY      (OpenAI)  optional OPENAI_MODEL,    default gpt-4o-mini
//
// Turn OFF "Verify JWT" for this function (the website calls it with the publishable key).

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const SYSTEM = `You are the movement-coaching assistant inside OsteoCare AI, a student-built
wearable that screens knee loading and foot pressure for early osteoarthritis (OA) awareness.
It is NOT a medical device. Rules:
- Never diagnose, never name a disease as present, never prescribe medication or dosages.
- Base every point on the numbers given; if data is thin, say so.
- Give practical, low-risk advice: footwear, walking pattern, pacing, warm-up, gentle
  strengthening (quadriceps, hips, calves), balance work, weight-bearing breaks.
- Say when to see a doctor or physiotherapist (pain, swelling, locking, giving way, or
  flags that persist).
- Plain English a college student understands. Short.
Reply with ONLY a JSON object, no markdown:
{"summary": string (2 sentences),
 "risk_level": "low" | "watch" | "attention",
 "recommendations": [{"title": string (max 6 words), "detail": string (1-2 sentences)}] (3 to 5 items),
 "see_professional": string (1 sentence)}`;

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": "application/json" },
  });
}

async function askClaude(key: string, prompt: string): Promise<string> {
  const r = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: {
      "x-api-key": key,
      "anthropic-version": "2023-06-01",
      "content-type": "application/json",
    },
    body: JSON.stringify({
      model: Deno.env.get("ANTHROPIC_MODEL") ?? "claude-haiku-5-5",
      max_tokens: 900,
      system: SYSTEM,
      messages: [{ role: "user", content: prompt }],
    }),
  });
  const j = await r.json();
  if (!r.ok) throw new Error(j?.error?.message ?? `Claude API error ${r.status}`);
  return (j.content ?? []).map((c: { text?: string }) => c.text ?? "").join("");
}

async function askOpenAI(key: string, prompt: string): Promise<string> {
  const r = await fetch("https://api.openai.com/v1/chat/completions", {
    method: "POST",
    headers: { Authorization: `Bearer ${key}`, "content-type": "application/json" },
    body: JSON.stringify({
      model: Deno.env.get("OPENAI_MODEL") ?? "gpt-4o-mini",
      response_format: { type: "json_object" },
      messages: [
        { role: "system", content: SYSTEM },
        { role: "user", content: prompt },
      ],
    }),
  });
  const j = await r.json();
  if (!r.ok) throw new Error(j?.error?.message ?? `OpenAI API error ${r.status}`);
  return j.choices?.[0]?.message?.content ?? "";
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "Use POST" }, 405);

  try {
    const body = await req.json();
    const metrics = body?.metrics ?? {};
    const flags = Array.isArray(body?.flags) ? body.flags.slice(0, 10) : [];
    const prompt =
      `Sensor summary for one leg (window: ${String(body?.window ?? "recent")}):\n` +
      JSON.stringify(metrics).slice(0, 3000) +
      `\n\nRule-based screening flags already shown to the user:\n` +
      JSON.stringify(flags).slice(0, 2000) +
      `\n\nUnits: pressure kPa, knee angle degrees from standing, gyro deg/s.` +
      ` heel/ball/toe_share = fraction of total foot load.` +
      (metrics?.single_mpu ? ` Only one IMU was working, so the knee angle is an estimate.` : "");

    const anthropicKey = Deno.env.get("ANTHROPIC_API_KEY");
    const openaiKey = Deno.env.get("OPENAI_API_KEY");
    let text: string;
    if (anthropicKey) text = await askClaude(anthropicKey, prompt);
    else if (openaiKey) text = await askOpenAI(openaiKey, prompt);
    else return json({ error: "No AI key set. Add ANTHROPIC_API_KEY or OPENAI_API_KEY in Edge Function secrets." }, 500);

    const start = text.indexOf("{");
    const end = text.lastIndexOf("}");
    if (start < 0 || end < start) throw new Error("AI reply was not JSON");
    const advice = JSON.parse(text.slice(start, end + 1));
    return json({ ...advice, generated_at: new Date().toISOString() });
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : String(e) }, 500);
  }
});
