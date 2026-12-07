import { defineSchema, defineTable } from "convex/server";
import { v } from "convex/values";

export default defineSchema({
  progress: defineTable({
    bookKey: v.string(),   // Normalized title or partial MD5
    bookTitle: v.string(), // Display title
    user: v.string(),      // Reader's name
    percent: v.number(),   // 0.0 to 1.0 (e.g., 0.425)
    page: v.optional(v.number()),
    totalPages: v.optional(v.number()),
    updatedAt: v.number(), // Unix timestamp (ms)
  })
    .index("by_book", ["bookKey"])
    .index("by_book_and_user", ["bookKey", "user"]),
});