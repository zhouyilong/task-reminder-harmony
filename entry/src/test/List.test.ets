import kindsTest from './Kinds.test';
import localUnitTest from './LocalUnit.test';
import lwwTest from './Lww.test';
import nlpTest from './Nlp.test';
import normalizeTest from './Normalize.test';
import reminderPlanTest from './ReminderPlan.test';
import sseParserTest from './SseParser.test';
import syncBatchTest from './SyncBatch.test';
import timeTest from './Time.test';

export default function testsuite(): void {
  localUnitTest();
  timeTest();
  normalizeTest();
  kindsTest();
  lwwTest();
  syncBatchTest();
  sseParserTest();
  nlpTest();
  reminderPlanTest();
}
