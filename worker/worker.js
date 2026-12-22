// MailTrack open tracker.
//
// The iOS app calls POST /api/sent after it sends a tracked email, and adds
// /open/<id>.gif to the HTML part. When the receiver's mail app loads that
// image this Worker records the open, and GET /api/opens tells the app.
// If the owner set a push topic (ntfy), the Worker also pushes a notification
// there so the phone hears about the open even when the app is closed.
//
// Routes:
//   POST /api/sent        {id, device, to, subject, sentAt?}   -> 200 {ok:true}
//   GET  /open/<id>.gif   (tracking pixel)                     -> 1x1 GIF
//   GET  /api/opens?device=<device>[&ids=<id>,<id>...]         -> {mails:[...], orphans:{id:[...]}}
//   POST /api/push        {device, topic}                      -> 200 {ok:true}
//   GET  /api/push?device=<device>                             -> {topic}
//   GET  /api/health                                           -> {ok:true}

const GIF = Uint8Array.from([
  0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x01, 0x00, 0x01, 0x00, 0x80, 0x00, 0x00,
  0x00, 0x00, 0x00, 0xff, 0xff, 0xff, 0x21, 0xf9, 0x04, 0x01, 0x00, 0x00, 0x00,
  0x00, 0x2c, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x02, 0x02,
  0x44, 0x01, 0x00, 0x3b,
]);

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
  });
}

// The tables are made once per Worker instance, not on every request.
let schemaPromise = null;
function ensureSchema(env) {
  if (!schemaPromise) {
    schemaPromise = env.DB.batch([
      env.DB.prepare(
        "CREATE TABLE IF NOT EXISTS mails (id TEXT PRIMARY KEY, device TEXT NOT NULL, to_addr TEXT NOT NULL, subject TEXT NOT NULL, sent_at INTEGER NOT NULL)"
      ),
      env.DB.prepare(
        "CREATE TABLE IF NOT EXISTS opens (id INTEGER PRIMARY KEY AUTOINCREMENT, mail_id TEXT NOT NULL, at INTEGER NOT NULL, ua TEXT)"
      ),
      env.DB.prepare(
        "CREATE TABLE IF NOT EXISTS devices (device TEXT PRIMARY KEY, push_topic TEXT NOT NULL)"
      ),
      env.DB.prepare("CREATE INDEX IF NOT EXISTS opens_mail ON opens(mail_id)"),
      env.DB.prepare("CREATE INDEX IF NOT EXISTS mails_device ON mails(device)"),
    ]).catch((e) => {
      // Try again on the next request after a failure.
      schemaPromise = null;
      throw e;
    });
  }
  return schemaPromise;
}

async function pushOpen(env, mail) {
  try {
    const row = await env.DB.prepare("SELECT push_topic FROM devices WHERE device = ?")
      .bind(mail.device)
      .first();
    const topic = row && row.push_topic;
    if (!topic) return;
    const body = `"${mail.subject || "(no subject)"}" to ${mail.to_addr || "the recipient"} was opened.`;
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), 10000);
    try {
      await fetch("https://ntfy.sh/" + encodeURIComponent(topic), {
        method: "POST",
        headers: {
          Title: "Email opened",
          Tags: "eyes",
          Priority: "default",
        },
        body,
        signal: ctl.signal,
      });
    } finally {
      clearTimeout(timer);
    }
  } catch {
    // A push failure must never stop the pixel.
  }
}

async function openRows(env, ids) {
  if (!ids.length) return [];
  const marks = ids.map(() => "?").join(",");
  const res = await env.DB.prepare(
    `SELECT mail_id, at, ua FROM opens WHERE mail_id IN (${marks}) ORDER BY at ASC`
  )
    .bind(...ids)
    .all();
  return res.results || [];
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const path = url.pathname;

    try {
      if (path === "/api/health") return json({ ok: true });

      if (request.method === "POST" && path === "/api/sent") {
        let body;
        try {
          body = await request.json();
        } catch {
          return json({ error: "bad json" }, 400);
        }
        const id = String(body.id || "").replace(/[^a-zA-Z0-9_-]/g, "").slice(0, 64);
        const device = String(body.device || "").slice(0, 80);
        const to = String(body.to || "").slice(0, 320);
        const subject = String(body.subject || "").slice(0, 500);
        const given = Number(body.sentAt);
        const sentAt = Number.isFinite(given) && given > 1000000000000 ? Math.round(given) : Date.now();
        if (!id || !device) return json({ error: "id and device are required" }, 400);
        await ensureSchema(env);
        await env.DB.prepare(
          "INSERT INTO mails (id, device, to_addr, subject, sent_at) VALUES (?, ?, ?, ?, ?) " +
          "ON CONFLICT(id) DO UPDATE SET device = excluded.device, to_addr = excluded.to_addr, " +
          "subject = excluded.subject, sent_at = excluded.sent_at"
        )
          .bind(id, device, to, subject, sentAt)
          .run();
        return json({ ok: true, id });
      }

      if (request.method === "POST" && path === "/api/push") {
        let body;
        try {
          body = await request.json();
        } catch {
          return json({ error: "bad json" }, 400);
        }
        const device = String(body.device || "").slice(0, 80);
        const topic = String(body.topic || "").trim();
        if (!device) return json({ error: "device is required" }, 400);
        await ensureSchema(env);
        if (!topic) {
          await env.DB.prepare("DELETE FROM devices WHERE device = ?").bind(device).run();
          return json({ ok: true, topic: "" });
        }
        if (!/^[A-Za-z0-9_-]{4,64}$/.test(topic)) {
          return json({ error: "topic must be 4-64 letters, numbers, - or _" }, 400);
        }
        await env.DB.prepare(
          "INSERT INTO devices (device, push_topic) VALUES (?, ?) " +
          "ON CONFLICT(device) DO UPDATE SET push_topic = excluded.push_topic"
        )
          .bind(device, topic)
          .run();
        return json({ ok: true, topic });
      }

      if (request.method === "GET" && path === "/api/push") {
        const device = url.searchParams.get("device") || "";
        if (!device) return json({ error: "device is required" }, 400);
        await ensureSchema(env);
        const row = await env.DB.prepare("SELECT push_topic FROM devices WHERE device = ?")
          .bind(device)
          .first();
        return json({ topic: (row && row.push_topic) || "" });
      }

      const pixel = path.match(/^\/open\/([a-zA-Z0-9_-]+)\.gif$/);
      if (pixel) {
        const id = pixel[1];
        try {
          await ensureSchema(env);
          await env.DB.prepare("INSERT INTO opens (mail_id, at, ua) VALUES (?, ?, ?)")
            .bind(id, Date.now(), (request.headers.get("user-agent") || "").slice(0, 300))
            .run();
          const mail = await env.DB.prepare("SELECT id, device, to_addr, subject FROM mails WHERE id = ?")
            .bind(id)
            .first();
          if (mail) {
            // The alert runs after the pixel is sent, so a slow ntfy never
            // delays the image the receiver's mail app waits for.
            ctx.waitUntil(pushOpen(env, mail));
          }
        } catch {
          // Never fail the pixel: the receiver still gets a 1x1 image.
        }
        return new Response(GIF, {
          headers: {
            "content-type": "image/gif",
            "cache-control": "no-store, no-cache, must-revalidate, max-age=0",
            "pragma": "no-cache",
            "expires": "0",
          },
        });
      }

      if (request.method === "GET" && path === "/api/opens") {
        const device = url.searchParams.get("device") || "";
        const ids = (url.searchParams.get("ids") || "")
          .split(",")
          .map((x) => x.replace(/[^a-zA-Z0-9_-]/g, ""))
          .filter((x) => x.length > 0 && x.length <= 64)
          .slice(0, 300);
        if (!device && !ids.length) return json({ error: "device is required" }, 400);
        await ensureSchema(env);
        const mails = device
          ? await env.DB.prepare(
              "SELECT id, to_addr, subject, sent_at FROM mails WHERE device = ? ORDER BY sent_at DESC LIMIT 200"
            )
              .bind(device)
              .all()
          : { results: [] };
        const rows = mails.results || [];
        const known = new Set(rows.map((m) => m.id));
        const allIds = Array.from(new Set([...known, ...ids]));
        const opens = await openRows(env, allIds);
        const byMail = {};
        for (const o of opens) {
          (byMail[o.mail_id] = byMail[o.mail_id] || []).push({ at: o.at, ua: o.ua || "" });
        }
        const out = rows.map((m) => ({
          id: m.id,
          to: m.to_addr,
          subject: m.subject,
          sentAt: m.sent_at,
          opens: byMail[m.id] || [],
        }));
        // Opens for mails the app knows locally but that are not stored under
        // this device (a sign-in on a new phone, or a late registration).
        const orphans = {};
        for (const id of ids) {
          if (!known.has(id) && byMail[id] && byMail[id].length) orphans[id] = byMail[id];
        }
        return json({ mails: out, orphans });
      }

      return json({ error: "not found" }, 404);
    } catch (e) {
      return json({ error: String(e && e.message ? e.message : e) }, 500);
    }
  },
};
