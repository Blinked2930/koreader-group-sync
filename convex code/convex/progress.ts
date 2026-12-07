import { internalMutation, internalQuery } from "./_generated/server";
import { v } from "convex/values";

export const upsertProgress = internalMutation({
  args: {
    bookKey: v.string(),
    bookTitle: v.string(),
    user: v.string(),
    percent: v.number(),
    page: v.optional(v.number()),
    totalPages: v.optional(v.number()),
  },
  handler: async (ctx, args) => {
    const existing = await ctx.db
      .query("progress")
      .withIndex("by_book_and_user", (q) =>
        q.eq("bookKey", args.bookKey).eq("user", args.user)
      )
      .unique();

    const payload = {
      ...args,
      updatedAt: Date.now(),
    };

    if (existing) {
      await ctx.db.patch(existing._id, payload);
    } else {
      await ctx.db.insert("progress", payload);
    }
  },
});

export const getBookProgress = internalQuery({
  args: { bookKey: v.string() },
  handler: async (ctx, args) => {
    const rows = await ctx.db
      .query("progress")
      .withIndex("by_book", (q) => q.eq("bookKey", args.bookKey))
      .collect();

    return rows.sort((a, b) => b.percent - a.percent);
  },
});