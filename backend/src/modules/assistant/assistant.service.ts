import type { PrismaClient, User } from "@prisma/client";
import { z } from "zod";
import { ageOn } from "../../lib/age.js";
import type { Clock } from "../../lib/clock.js";
import { AppError } from "../../lib/errors.js";
import {
  AiUnavailableError,
  type AiProvider,
  type AssistantAnswer,
} from "../ai/ai.types.js";
import { DEFAULT_REMINDERS } from "../calendar/calendar.schemas.js";
import type { ConfigService } from "../config/config.service.js";
import type { ExamsService } from "../exams/exams.service.js";
import type { SessionsService } from "../sessions/sessions.service.js";
import { TutorBody } from "../tutor/tutor.service.js";

export const AssistantBody = TutorBody.and(
  z.object({
    /** The phone's offset from UTC, so "tomorrow at 10" lands on the right local moment. */
    utcOffsetMinutes: z.number().int().min(-720).max(840).default(0),
  }),
);
export type AssistantInput = z.infer<typeof AssistantBody>;

/** A calendar item Mimi offers to add. Nothing is saved until the student taps Add (POST /v1/calendar). */
export interface EventProposal {
  kind: "EXAM" | "CLASS" | "ASSIGNMENT" | "EVENT";
  title: string;
  subject: string;
  startsAt: string;
  allDay: boolean;
  reminders: number[];
}

export interface AssistantReply {
  reply: string;
  proposal: EventProposal | null;
  remainingToday: number;
}

const DAY_MS = 24 * 3_600_000;
/** Mimi and the AI study helper share one daily allowance. */
const AI_CHAT_KINDS = ["TUTOR", "ASSISTANT"];
const WEEKDAYS = [
  "Sunday",
  "Monday",
  "Tuesday",
  "Wednesday",
  "Thursday",
  "Friday",
  "Saturday",
];
const MONTHS = [
  "January",
  "February",
  "March",
  "April",
  "May",
  "June",
  "July",
  "August",
  "September",
  "October",
  "November",
  "December",
];

/** A UTC instant seen in the student's time zone: read it with the getUTC* methods. */
const local = (d: Date, offsetMinutes: number) =>
  new Date(d.getTime() + offsetMinutes * 60_000);
const two = (n: number) => String(n).padStart(2, "0");
const dayText = (d: Date) =>
  `${WEEKDAYS[d.getUTCDay()]} ${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
const timeText = (d: Date) =>
  `${two(d.getUTCHours())}:${two(d.getUTCMinutes())}`;

/**
 * Mimi: a cute voice assistant that explains topics, answers "when is my next exam?" from the
 * student's own calendar, and turns "my maths exam is on Friday at 10" into a calendar item to confirm.
 */
export class AssistantService {
  constructor(
    private readonly prisma: PrismaClient,
    private readonly ai: AiProvider,
    private readonly config: ConfigService,
    private readonly sessions: SessionsService,
    private readonly exams: ExamsService,
    private readonly clock: Clock,
  ) {}

  async reply(student: User, input: AssistantInput): Promise<AssistantReply> {
    await this.sessions.assertStudyAllowed(student);
    const settings = await this.config.get();
    const assistant = this.ai.assistant?.bind(this.ai);
    if (!settings.aiEnabled || this.ai.source !== "AI" || !assistant) {
      throw new AppError(503, "AI_OFF", "Mimi is not switched on yet.");
    }
    if (await this.exams.hasRunningExam(student.id)) {
      throw new AppError(
        409,
        "EXAM_IN_PROGRESS",
        "Mimi takes a break while your exam is open. Good luck!",
      );
    }

    const now = this.clock();
    // Take a slot first and count after (ours included), so parallel requests cannot all slip under the limit.
    const slot = await this.prisma.aiUsage.create({
      data: { userId: student.id, kind: "ASSISTANT", createdAt: now },
    });
    const used = await this.prisma.aiUsage.count({
      where: {
        userId: student.id,
        kind: { in: AI_CHAT_KINDS },
        createdAt: { gt: new Date(now.getTime() - DAY_MS) },
      },
    });
    if (used > settings.tutorDailyLimit) {
      await this.prisma.aiUsage.delete({ where: { id: slot.id } });
      throw new AppError(
        429,
        "TUTOR_LIMIT",
        "We've chatted a lot today! Let's talk again tomorrow.",
      );
    }

    const offset = input.utcOffsetMinutes;
    const session = await this.sessions.findActive(student.id);
    let answer: AssistantAnswer;
    try {
      answer = await assistant(input.messages, {
        name: student.name.split(/\s+/)[0] ?? student.name,
        age: ageOn(student.dateOfBirth, now),
        subject: session?.subject,
        topics: session?.topics,
        today: dayText(local(now, offset)),
        upcoming: await this.upcoming(student.id, now, offset),
      });
    } catch (err) {
      // A failed answer does not use up a question.
      await this.prisma.aiUsage
        .delete({ where: { id: slot.id } })
        .catch(() => undefined);
      if (err instanceof AiUnavailableError)
        throw new AppError(503, "AI_UNAVAILABLE", err.message);
      throw err;
    }

    return {
      reply: answer.reply.trim() || "Hmm, could you say that again?",
      proposal: toProposal(answer.addEvent, now, offset),
      remainingToday: Math.max(0, settings.tutorDailyLimit - used),
    };
  }

  /** The student's next calendar items as readable lines in their time zone, for Mimi to answer from. */
  private async upcoming(
    userId: string,
    now: Date,
    offset: number,
  ): Promise<string[]> {
    const [dated, weekly] = await Promise.all([
      this.prisma.calendarEvent.findMany({
        where: {
          userId,
          weekly: false,
          startsAt: { gte: new Date(now.getTime() - DAY_MS / 2) },
        },
        orderBy: [{ startsAt: "asc" }, { id: "asc" }],
        take: 15,
      }),
      this.prisma.calendarEvent.findMany({
        where: {
          userId,
          weekly: true,
          OR: [{ repeatUntil: null }, { repeatUntil: { gte: now } }],
        },
        orderBy: [{ startsAt: "asc" }, { id: "asc" }],
        take: 8,
      }),
    ]);
    const line = (e: (typeof dated)[number], when: string) =>
      [e.kind, e.title.slice(0, 80), e.subject.slice(0, 40), when]
        .filter(Boolean)
        .join(" | ");
    return [
      ...dated.map((e) => {
        const d = local(e.startsAt, offset);
        return line(
          e,
          e.allDay ? dayText(d) : `${dayText(d)} at ${timeText(d)}`,
        );
      }),
      ...weekly.map((e) => {
        const d = local(e.startsAt, offset);
        return line(e, `every ${WEEKDAYS[d.getUTCDay()]} at ${timeText(d)}`);
      }),
    ];
  }
}

/**
 * Turns the AI's date and time into a calendar item in the student's time zone. Anything that
 * isn't a real future date is dropped, so Mimi can never offer a broken or past item.
 */
export function toProposal(
  event: AssistantAnswer["addEvent"],
  now: Date,
  offsetMinutes: number,
): EventProposal | null {
  if (!event) return null;
  const date = /^(\d{4})-(\d{2})-(\d{2})$/.exec(event.date.trim());
  const time = /^(\d{1,2}):(\d{2})$/.exec(event.time.trim());
  const title = event.title.trim().slice(0, 120);
  if (!date || !title) return null;
  const [year, month, day] = [
    Number(date[1]),
    Number(date[2]),
    Number(date[3]),
  ];
  const [hour, minute] = time ? [Number(time[1]), Number(time[2])] : [0, 0];
  if (hour > 23 || minute > 59) return null;
  const wall = Date.UTC(year, month - 1, day, hour, minute);
  const check = new Date(wall);
  if (
    check.getUTCFullYear() !== year ||
    check.getUTCMonth() !== month - 1 ||
    check.getUTCDate() !== day
  )
    return null;
  const startsAt = new Date(wall - offsetMinutes * 60_000);
  // An all-day item counts until the end of its day; a timed one must still be ahead.
  const endsBy = time ? startsAt.getTime() : startsAt.getTime() + DAY_MS;
  if (
    endsBy <= now.getTime() ||
    startsAt.getTime() > now.getTime() + 2 * 365 * DAY_MS
  )
    return null;
  return {
    kind: event.kind,
    title,
    subject: event.subject.trim().slice(0, 80),
    startsAt: startsAt.toISOString(),
    allDay: !time,
    reminders: DEFAULT_REMINDERS[event.kind],
  };
}
