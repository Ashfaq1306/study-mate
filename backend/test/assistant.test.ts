import { afterAll, beforeEach, describe, expect, it } from "vitest";
import type {
  AiProvider,
  AssistantAnswer,
  AssistantContext,
  TutorMessage,
} from "../src/modules/ai/ai.types.js";
import { PracticeProvider } from "../src/modules/ai/practice.provider.js";
import { toProposal } from "../src/modules/assistant/assistant.service.js";
import {
  bearer,
  createTestApp,
  DOB,
  prisma,
  resetDatabase,
  signUp,
  type SignedInAccount,
  type TestContext,
} from "./helpers.js";

/** Answers whatever the test sets, and remembers what Mimi was told. */
class MimiAi implements AiProvider {
  readonly source = "AI" as const;
  answer: AssistantAnswer = { reply: "Hello!", addEvent: null };
  lastContext: AssistantContext | null = null;
  lastMessages: TutorMessage[] = [];
  generateExam() {
    return Promise.resolve([]);
  }
  gradeShortAnswers() {
    return Promise.resolve([]);
  }
  tutor() {
    return Promise.resolve("A tutor answer.");
  }
  extractCalendar() {
    return Promise.resolve([]);
  }
  assistant(messages: TutorMessage[], context: AssistantContext) {
    this.lastMessages = messages;
    this.lastContext = context;
    return Promise.resolve(this.answer);
  }
}

let ctx: TestContext;
let ai: MimiAi;
let student: SignedInAccount;

const post = (account: SignedInAccount, url: string, payload: object) =>
  ctx.app.inject({
    method: "POST",
    url,
    payload,
    headers: bearer(account.accessToken),
  });
const ask = (text: string, utcOffsetMinutes = 360) =>
  post(student, "/v1/assistant", {
    messages: [{ role: "user", content: text }],
    utcOffsetMinutes,
  });

beforeEach(async () => {
  await resetDatabase();
  ai = new MimiAi();
  ctx = await createTestApp({ ai });
  student = await signUp(ctx, {
    dateOfBirth: DOB.student16,
    name: "Nadia Rahman",
  });
});

afterAll(async () => {
  await prisma.$disconnect();
});

describe("Mimi, the assistant", () => {
  it("answers from the student calendar, in their time zone (clock: 1 June 2026, 08:00 UTC)", async () => {
    await post(student, "/v1/calendar", {
      kind: "EXAM",
      title: "Physics midterm",
      subject: "Physics",
      startsAt: "2026-06-03T04:00:00Z",
    });
    await post(student, "/v1/calendar", {
      kind: "CLASS",
      title: "Maths coaching",
      startsAt: "2026-06-02T10:00:00Z",
      weekly: true,
    });
    await post(student, "/v1/calendar", {
      kind: "EXAM",
      title: "Old quiz",
      startsAt: "2026-05-01T04:00:00Z",
    });
    ai.answer = {
      reply: "Your Physics midterm is on Wednesday at 10.",
      addEvent: null,
    };

    const res = await ask("When is my next exam?");
    expect(res.statusCode).toBe(200);
    expect(res.json()).toMatchObject({
      reply: "Your Physics midterm is on Wednesday at 10.",
      proposal: null,
    });
    expect(ai.lastContext).toMatchObject({
      name: "Nadia",
      today: "Monday 1 June 2026",
    });
    // Dhaka (UTC+6): 04:00 UTC is 10:00 local; past items are left out.
    expect(ai.lastContext?.upcoming).toEqual([
      "EXAM | Physics midterm | Physics | Wednesday 3 June 2026 at 10:00",
      "CLASS | Maths coaching | every Tuesday at 16:00",
    ]);
  });

  it("offers a calendar item to confirm, converted from local time; nothing is saved yet", async () => {
    ai.answer = {
      reply: "Done! Tap Add to save it.",
      addEvent: {
        kind: "EXAM",
        title: "Maths final",
        subject: "Mathematics",
        date: "2026-06-20",
        time: "10:00",
      },
    };
    const res = await ask("My maths final is on 20 June at 10am, remind me");
    expect(res.json().proposal).toEqual({
      kind: "EXAM",
      title: "Maths final",
      subject: "Mathematics",
      startsAt: "2026-06-20T04:00:00.000Z",
      allDay: false,
      reminders: [1440, 60],
    });
    expect(await prisma.calendarEvent.count()).toBe(0);
  });

  it("never offers an impossible or past date", () => {
    const now = new Date("2026-06-01T08:00:00Z");
    const exam = { kind: "EXAM" as const, title: "Test", subject: "" };
    expect(
      toProposal({ ...exam, date: "2026-02-30", time: "" }, now, 0),
    ).toBeNull();
    expect(
      toProposal({ ...exam, date: "2026-05-31", time: "09:00" }, now, 0),
    ).toBeNull();
    expect(
      toProposal({ ...exam, date: "2026-06-01", time: "07:00" }, now, 0),
    ).toBeNull();
    expect(
      toProposal({ ...exam, date: "next Friday", time: "" }, now, 0),
    ).toBeNull();
    expect(
      toProposal({ ...exam, date: "2026-06-05", time: "25:00" }, now, 0),
    ).toBeNull();
    expect(
      toProposal(
        { ...exam, title: "  ", date: "2026-06-05", time: "" },
        now,
        0,
      ),
    ).toBeNull();
    // No time: an all-day item, still offered later the same day.
    expect(
      toProposal({ ...exam, date: "2026-06-01", time: "" }, now, 0),
    ).toMatchObject({ allDay: true, startsAt: "2026-06-01T00:00:00.000Z" });
  });

  it("shares the daily allowance with the AI study helper", async () => {
    const admin = await signUp(ctx, {
      role: "PARENT",
      dateOfBirth: DOB.parent,
      name: "Owner",
    });
    await prisma.user.update({
      where: { id: admin.userId },
      data: { role: "ADMIN" },
    });
    await ctx.app.inject({
      method: "PATCH",
      url: "/v1/admin/settings",
      payload: { tutorDailyLimit: 2 },
      headers: bearer(admin.accessToken),
    });

    expect(
      (
        await post(student, "/v1/tutor", {
          messages: [{ role: "user", content: "Hi" }],
        })
      ).statusCode,
    ).toBe(200);
    const second = await ask("Hi Mimi");
    expect(second.statusCode).toBe(200);
    expect(second.json().remainingToday).toBe(0);
    expect((await ask("One more?")).json().error.code).toBe("TUTOR_LIMIT");
  });

  it("is for students only, and off without a real AI", async () => {
    const parent = await signUp(ctx, {
      role: "PARENT",
      dateOfBirth: DOB.parent,
    });
    expect(
      (
        await post(parent, "/v1/assistant", {
          messages: [{ role: "user", content: "Hi" }],
        })
      ).statusCode,
    ).toBe(403);

    await ctx.app.close();
    ctx = await createTestApp({ ai: new PracticeProvider() });
    student = await signUp(ctx, { dateOfBirth: DOB.student16 });
    expect((await ask("Hi")).json().error.code).toBe("AI_OFF");
  });

  it("checks the conversation it is sent", async () => {
    const res = await post(student, "/v1/assistant", {
      messages: [{ role: "assistant", content: "Hi" }],
    });
    expect(res.statusCode).toBe(400);
  });
});
