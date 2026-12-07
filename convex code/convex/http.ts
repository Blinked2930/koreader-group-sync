import { httpRouter } from "convex/server";
import { httpAction } from "./_generated/server";
import { internal } from "./_generated/api";

const http = httpRouter();

function isAuthorized(request: Request): boolean {
  const secret = process.env.GROUP_SECRET;
  if (!secret) return true; // Optional: set GROUP_SECRET in Convex dashboard
  return request.headers.get("x-group-secret") === secret;
}

http.route({
  path: "/sync",
  method: "POST",
  handler: httpAction(async (ctx, request) => {
    if (!isAuthorized(request)) {
      return new Response("Unauthorized", { status: 401 });
    }

    const body = await request.json();
    await ctx.runMutation(internal.progress.upsertProgress, {
      bookKey: String(body.bookKey),
      bookTitle: String(body.bookTitle || body.bookKey),
      user: String(body.user),
      percent: Number(body.percent),
      page: body.page ? Number(body.page) : undefined,
      totalPages: body.totalPages ? Number(body.totalPages) : undefined,
    });

    return new Response(JSON.stringify({ ok: true }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  }),
});

http.route({
  path: "/sync",
  method: "GET",
  handler: httpAction(async (ctx, request) => {
    if (!isAuthorized(request)) {
      return new Response("Unauthorized", { status: 401 });
    }

    const url = new URL(request.url);
    const bookKey = url.searchParams.get("bookKey");
    if (!bookKey) {
      return new Response("Missing bookKey", { status: 400 });
    }

    const readers = await ctx.runQuery(internal.progress.getBookProgress, {
      bookKey,
    });

    return new Response(JSON.stringify({ readers }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  }),
});

export default http;