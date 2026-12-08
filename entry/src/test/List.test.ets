import focusStatsTest from './FocusStats.test';
import holidaysTest from './Holidays.test';
import quadrantTest from './Quadrant.test';
import reviewTest from './Review.test';
import countdownTest from './Countdown.test';
import dueTest from './Due.test';
import lunarTest from './Lunar.test';
import kindsTest from './Kinds.test';
import localUnitTest from './LocalUnit.test';
import lwwTest from './Lww.test';
import markdownTest from './Markdown.test';
import nlpTest from './Nlp.test';
import normalizeTest from './Normalize.test';
import recurringTest from './Recurring.test';
import reminderPlanTest from './ReminderPlan.test';
import sseParserTest from './SseParser.test';
import syncBatchTest from './SyncBatch.test';
import timeTest from './Time.test';

export default function testsuite(): void {
  localUnitTest();
  timeTest();
  normalizeTest();
  markdownTest();
  kindsTest();
  lwwTest();
  syncBatchTest();
  sseParserTest();
  nlpTest();
  recurringTest();
  countdownTest();
  dueTest();
  lunarTest();
  reminderPlanTest();
  holidaysTest();
  quadrantTest();
  focusStatsTest();
  reviewTest();
}
