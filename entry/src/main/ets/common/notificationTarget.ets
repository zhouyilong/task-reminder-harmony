export type NotificationTargetKind = 'task' | 'recurring' | 'chat' | 'family';

export interface NotificationTarget {
  kind: NotificationTargetKind;
  id: string;
}

const TARGET_PREFIX = 'taskreminder://open?';

export function buildTargetUri(target: NotificationTarget): string {
  return TARGET_PREFIX + 'kind=' + target.kind + '&id=' + encodeURIComponent(target.id);
}

export function parseTargetUri(uri: string): NotificationTarget | null {
  if (!uri.startsWith(TARGET_PREFIX) || uri.includes('#')) {
    return null;
  }
  let kind: string | undefined;
  let id: string | undefined;
  try {
    for (const parameter of uri.slice(TARGET_PREFIX.length).split('&')) {
      if (parameter.startsWith('kind=') && kind === undefined) {
        kind = decodeURIComponent(parameter.slice(5));
      } else if (parameter.startsWith('id=') && id === undefined) {
        id = decodeURIComponent(parameter.slice(3));
      } else {
        return null;
      }
    }
  } catch (error) {
    return null;
  }
  if ((kind === 'task' || kind === 'recurring' || kind === 'chat' || kind === 'family') &&
    id !== undefined && id.trim().length > 0) {
    return { kind: kind, id: id };
  }
  return null;
}
