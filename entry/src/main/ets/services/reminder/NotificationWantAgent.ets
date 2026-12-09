import { common, Want, WantAgent, wantAgent } from '@kit.AbilityKit';
import { NOTIFY_TARGET_KEY } from '../../common/constants';
import { Logger } from '../../common/logger';

export async function createNotificationWantAgent(context: common.UIAbilityContext, targetUri: string,
  requestCode: number): Promise<WantAgent | undefined> {
  const parameters: Record<string, Object> = {};
  parameters[NOTIFY_TARGET_KEY] = targetUri;
  const want: Want = {
    bundleName: context.abilityInfo.bundleName,
    abilityName: context.abilityInfo.name,
    uri: targetUri,
    parameters: parameters
  };
  try {
    return await wantAgent.getWantAgent({
      wants: [want],
      operationType: wantAgent.OperationType.START_ABILITY,
      requestCode: requestCode,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    }) ?? undefined;
  } catch (error) {
    Logger.warn('NotificationWantAgent', '创建通知点击目标失败');
    return undefined;
  }
}
