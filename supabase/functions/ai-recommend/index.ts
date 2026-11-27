// Supabase Edge Function: ai-recommend
// Takes summarised sensor metrics and returns movement advice.
// Two reply formats: the original website format, and schema "v2" used by the Flutter app.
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

// v2 (Flutter app): structured advice. Request body:
//   {schema: "v2", metrics: {...session summary...}, flags: [{code, severity, message}],
//    persistent_flags: {code: sessions_seen_in_last_5}, window: string}
const SYSTEM_V2 = `You are the movement-coaching assistant inside OsteoCare AI, a student-built
wearable that SCREENS knee motion and foot pressure for early osteoarthritis awareness.
It is a screening tool, NOT a medical device. Rules:
- Never diagnose. Never say a disease or injury is present. No medication or dosages.
- Base every point on the numbers given. If data is thin or the knee angle is an estimate, say so.
- Practical, low-risk advice: walking pattern, pacing, warm-up, gentle strengthening (quadriceps,
  hamstrings, hips, calves), range-of-motion and balance work, weight-bearing breaks, footwear.
- Set see_doctor true when red flags persist across sessions (persistent_flags count >= 3),
  when several alert-level flags appear together, or for pain, swelling, locking or giving way.
- Plain English a college student understands. Short sentences.
Reply with ONLY a JSON object, no markdown:
{"summary": string (2-3 sentences),
 "concerns": [string] (0-4 items, each one sentence, cite the number),
 "exercises": [{"name": string, "how": string (1-2 sentences), "dose": string (e.g. "2 x 10, daily")}] (2-4 items),
 "lifestyle_tips": [string] (1-3),
 "footwear_tips": [string] (0-2),
 "see_doctor": boolean,
 "reason": string (1 sentence explaining see_doctor)}`;

function asStrings(v: unknown, max: number): string[] {
  return Array.isArray(v) ? v.map((x) => String(x)).filter((x) => x.length > 0).slice(0, max) : [];
}

function normaliseV2(a: Record<string, unknown>) {
  const ex = Array.isArray(a.exercises) ? a.exercises : [];
  return {
    summary: String(a.summary ?? ""),
    concerns: asStrings(a.concerns, 4),
    exercises: ex.slice(0, 4).map((e: any) =>
      typeof e === "string"
        ? { name: e, how: "", dose: "" }
        : { name: String(e?.name ?? ""), how: String(e?.how ?? ""), dose: String(e?.dose ?? "") }
    ),
    lifestyle_tips: asStrings(a.lifestyle_tips, 3),
    footwear_tips: asStrings(a.footwear_tips, 2),
    see_doctor: a.see_doctor === true,
    reason: String(a.reason ?? ""),
  };
}

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": "application/json" },
  });
}

async function askClaude(key: string, prompt: string, system = SYSTEM): Promise<string> {
  const r = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: {
      "x-api-key": key,
      "anthropic-version": "2023-06-01",
      "content-type": "application/json",
    },
    body: JSON.stringify({
      model: Deno.env.get("ANTHROPIC_MODEL") ?? "claude-haiku-5-5",
      max_tokens: 1500,
      system,
      messages: [{ role: "user", content: prompt }],
    }),
  });
  const j = await r.json();
  if (!r.ok) throw new Error(j?.error?.message ?? `Claude API error ${r.status}`);
  return (j.content ?? []).map((c: { text?: string }) => c.text ?? "").join("");
}

async function askOpenAI(key: string, prompt: string, system = SYSTEM): Promise<string> {
  const r = await fetch("https://api.openai.com/v1/chat/completions", {
    method: "POST",
    headers: { Authorization: `Bearer ${key}`, "content-type": "application/json" },
    body: JSON.stringify({
      model: Deno.env.get("OPENAI_MODEL") ?? "gpt-4o-mini",
      response_format: { type: "json_object" },
      messages: [
        { role: "system", content: system },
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
    const v2 = body?.schema === "v2";
    if (v2) {
      // Summary metrics + flags only (never raw samples).
      const prompt2 =
        `Gait session summary for one leg (${String(body?.window ?? "recent session")}):\n` +
        JSON.stringify(metrics).slice(0, 6000) +
        `\n\nScreening flags from the app's rules:\n` + JSON.stringify(flags).slice(0, 2000) +
        `\n\nHow many of the user's last 5 sessions showed each flag:\n` +
        JSON.stringify(body?.persistent_flags ?? {}).slice(0, 1000) +
        `\n\nUnits: knee angles in degrees (0 = straight), pressure as % of body weight ` +
        `(relative, from 3 insole sensors: heel, ball, toe), cadence steps/min, impact in g, ` +
        `stride length and speed are rough estimates.` +
        (metrics?.knee?.is_estimate ? ` The thigh sensor was not working, so knee angles are estimates.` : "");
      const aKey = Deno.env.get("ANTHROPIC_API_KEY");
      const oKey = Deno.env.get("OPENAI_API_KEY");
      let t: string;
      if (aKey) t = await askClaude(aKey, prompt2, SYSTEM_V2);
      else if (oKey) t = await askOpenAI(oKey, prompt2, SYSTEM_V2);
      else return json({ error: "No AI key set. Add ANTHROPIC_API_KEY or OPENAI_API_KEY in Edge Function secrets." }, 500);
      const s0 = t.indexOf("{"), s1 = t.lastIndexOf("}");
      if (s0 < 0 || s1 < s0) throw new Error("AI reply was not JSON");
      return json({ ...normaliseV2(JSON.parse(t.slice(s0, s1 + 1))), generated_at: new Date().toISOString() });
    }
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
