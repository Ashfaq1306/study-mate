import { z } from 'zod';
import type { QuestionType } from '../sessions/sessions.schemas.js';

export interface ExamSpec {
  subject: string;
  topics: string;
  difficulty: 'EASY' | 'MEDIUM' | 'HARD';
  count: number;
  types: QuestionType[];
  /** Student's age, so wording and level fit. */
  age: number;
  /** The student's plan or notes. */
  notes?: string;
  /** Photos of the pages they studied: questions come from these. */
  images?: { mediaType: 'image/jpeg' | 'image/png' | 'image/webp'; data: string }[];
}

/**
 * A generated question. For MCQ `answer` is the index of the correct option
 * ("0"–"3"); for TRUE_FALSE it is "true" or "false"; for SHORT it is a model
 * answer, with `keyPoints` a grader can look for.
 */
export const GeneratedQuestionSchema = z.object({
  type: z.enum(['MCQ', 'TRUE_FALSE', 'SHORT']),
  prompt: z.string().min(3).max(600),
  options: z.array(z.string().min(1).max(200)).max(4),
  answer: z.string().min(1).max(400),
  keyPoints: z.array(z.string().min(1).max(120)).max(6),
  explanation: z.string().max(600),
});
export type GeneratedQuestion = z.infer<typeof GeneratedQuestionSchema>;

export const GeneratedExamSchema = z.object({ questions: z.array(GeneratedQuestionSchema) });

/** What the model is asked to return. Limits are applied per question afterwards. */
export const AiExamSchema = z.object({
  questions: z.array(
    z.object({
      type: z.enum(['MCQ', 'TRUE_FALSE', 'SHORT']),
      prompt: z.string(),
      options: z.array(z.string()),
      answer: z.string(),
      keyPoints: z.array(z.string()),
      explanation: z.string(),
    }),
  ),
});

export const AiGradesSchema = z.object({
  grades: z.array(z.object({ id: z.string(), score: z.number(), feedback: z.string() })),
});

export interface ShortAnswerToGrade {
  id: string;
  question: string;
  modelAnswer: string;
  keyPoints: string[];
  studentAnswer: string;
}

export const ShortAnswerGradesSchema = z.object({
  grades: z.array(
    z.object({
      id: z.string(),
      /** 0 = wrong, 0.5 = partly right, 1 = right. */
      score: z.number().min(0).max(1),
      feedback: z.string().max(300),
    }),
  ),
});
export type ShortAnswerGrade = z.infer<typeof ShortAnswerGradesSchema>['grades'][number];

export interface TutorMessage {
  role: 'user' | 'assistant';
  content: string;
}

export interface TutorContext {
  name: string;
  age: number;
  subject?: string;
  topics?: string;
}

/** What Mimi, the study assistant, knows besides the chat: the student and their calendar. */
export interface AssistantContext extends TutorContext {
  /** Today in the student's time zone, e.g. "Friday 13 December 2026". */
  today: string;
  /** Upcoming calendar items, one readable line each, soonest first. */
  upcoming: string[];
}

/** Mimi's answer: what to say, and optionally a calendar item to offer (the student confirms before it is saved). */
export const AssistantAnswerSchema = z.object({
  reply: z.string(),
  addEvent: z
    .object({
      kind: z.enum(['EXAM', 'CLASS', 'ASSIGNMENT', 'EVENT']),
      title: z.string(),
      subject: z.string(),
      /** YYYY-MM-DD */
      date: z.string(),
      /** HH:MM (24-hour), or "" when no time was given. */
      time: z.string(),
    })
    .nullable(),
});
export type AssistantAnswer = z.infer<typeof AssistantAnswerSchema>;

/** An item the AI found in an academic calendar or timetable. */
export const ExtractedEventSchema = z.object({
  kind: z.enum(['EXAM', 'CLASS', 'ASSIGNMENT', 'HOLIDAY', 'EVENT']),
  title: z.string(),
  subject: z.string(),
  /** YYYY-MM-DD. For a weekly class with no date, the first date it happens on or after today. */
  date: z.string(),
  /** YYYY-MM-DD for multi-day items (holidays, exam weeks), else "". */
  endDate: z.string(),
  /** HH:MM (24h) or "" for all-day items. */
  startTime: z.string(),
  endTime: z.string(),
  /** True for timetable classes that repeat every week. */
  weekly: z.boolean(),
  location: z.string(),
});
export type ExtractedEvent = z.infer<typeof ExtractedEventSchema>;
export const ExtractedCalendarSchema = z.object({ events: z.array(ExtractedEventSchema) });

export interface CalendarSource {
  /** Pasted text, if any. */
  text?: string;
  /** A PDF or photo of the calendar or timetable. */
  file?: { mediaType: 'application/pdf' | 'image/jpeg' | 'image/png' | 'image/webp'; data: string };
  /** The student's local date (YYYY-MM-DD), to place undated weekly classes. */
  today: string;
}

/** The AI behind exams and the study helper. */
/** Whether the configured AI answers right now (see AiStatusService). Never includes secrets. */
export type AiHealthState =
  | 'UNCHECKED'
  | 'OK' | 'KEY_REJECTED' | 'BUSY' | 'NO_MODEL' | 'UNREACHABLE' | 'ERROR' | 'NOT_CONFIGURED';

export interface AiHealth {
  state: AiHealthState;
  /** The model that answered, when one did. */
  model?: string;
}

export interface AiProvider {
  /** 'AI' for a real model, 'PRACTICE' for the built-in fallback. */
  readonly source: 'AI' | 'PRACTICE';
  generateExam(spec: ExamSpec): Promise<GeneratedQuestion[]>;
  gradeShortAnswers(items: ShortAnswerToGrade[]): Promise<ShortAnswerGrade[]>;
  tutor(messages: TutorMessage[], context: TutorContext): Promise<string>;
  /** Mimi: chats, explains topics and suggests calendar items. The practice provider has none. */
  assistant?(messages: TutorMessage[], context: AssistantContext): Promise<AssistantAnswer>;
  /** Reads an academic calendar, exam routine or class timetable. */
  extractCalendar(source: CalendarSource): Promise<ExtractedEvent[]>;
  /** A tiny request that shows whether the key and model work. Practice questions have none. */
  check?(): Promise<AiHealth>;
}

export class AiUnavailableError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'AiUnavailableError';
  }
}
