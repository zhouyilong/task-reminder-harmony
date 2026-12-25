import { describe, expect, it } from '@ohos/hypium';
import { buildTargetUri, parseTargetUri } from '../main/ets/common/notificationTarget';
import { reminderPlanTargetUri } from '../main/ets/services/reminder/ReminderPlanUtils';

export default function notificationTargetTest(): void {
  describe('NotificationTarget', () => {
    it('roundTripsEncodedIdsAndAllowsReorderedFields', 0, () => {
      const uri = buildTargetUri({ kind: 'chat', id: '群 😀&=+%/#?' });
      expect(uri).assertEqual('taskreminder://open?kind=chat&id=%E7%BE%A4%20%F0%9F%98%80%26%3D%2B%25%2F%23%3F');
      expect(parseTargetUri(uri)?.kind).assertEqual('chat');
      expect(parseTargetUri(uri)?.id).assertEqual('群 😀&=+%/#?');
      expect(parseTargetUri('taskreminder://open?id=42&kind=task')?.kind).assertEqual('task');
    });

    it('rejectsInvalidAndAmbiguousTargets', 0, () => {
      expect(parseTargetUri('https://open?kind=task&id=42')).assertNull();
      expect(parseTargetUri('taskreminder://open?kind=unknown&id=42')).assertNull();
      expect(parseTargetUri('taskreminder://open?kind=task')).assertNull();
      expect(parseTargetUri('taskreminder://open?kind=task&id=')).assertNull();
      expect(parseTargetUri('taskreminder://open?kind=task&id=%ZZ')).assertNull();
      expect(parseTargetUri('taskreminder://open?kind=task&id=42&id=43')).assertNull();
      expect(parseTargetUri('taskreminder://open?kind=task&id=42#fragment')).assertNull();
    });

    it('mapsReminderOccurrencesToTheUnderlyingItem', 0, () => {
      expect(reminderPlanTargetUri('task:a/b@10')).assertEqual('taskreminder://open?kind=task&id=a%2Fb');
      expect(reminderPlanTargetUri('recurring:abc#advance')).assertEqual('taskreminder://open?kind=recurring&id=abc');
      expect(reminderPlanTargetUri('family:sp1|e1|once@2026-12-25T09:00:00'))
        .assertEqual('taskreminder://open?kind=family&id=sp1%7Ce1%7Conce');
      expect(reminderPlanTargetUri('review:offwork')).assertUndefined();
    });
  });
}
