import reminderDataTest from './ReminderData.test';
import abilityTest from './Ability.test';
import sseParserTest from './SseParser.test';

export default function testsuite() {
  abilityTest();
  reminderDataTest();
  sseParserTest();
}
