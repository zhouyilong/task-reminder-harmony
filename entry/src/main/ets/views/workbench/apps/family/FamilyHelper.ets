// 家庭日历 UI 公共颜色映射与工具（v3.2.27）。

import { resolveWorkbenchColor } from '../../../../common/workbenchIcons';
import { FamilyEntry, FamilyPerson } from '../../../../models/familyModels';

export function familyColorResource(color: string): Resource {
  switch (resolveWorkbenchColor(color)) {
    case 'blue':
      return $r('app.color.wb_app_blue_bg');
    case 'violet':
      return $r('app.color.wb_app_violet_bg');
    case 'green':
      return $r('app.color.wb_app_green_bg');
    case 'amber':
      return $r('app.color.wb_app_amber_bg');
    case 'rose':
      return $r('app.color.wb_app_rose_bg');
    case 'cyan':
      return $r('app.color.wb_app_cyan_bg');
    case 'orange':
      return $r('app.color.wb_app_orange_bg');
    default:
      return $r('app.color.wb_app_slate_bg');
  }
}

export function familyColorName(color: string): string {
  switch (resolveWorkbenchColor(color)) {
    case 'blue':
      return '晴蓝';
    case 'rose':
      return '玫红';
    case 'green':
      return '翠绿';
    case 'amber':
      return '琥珀';
    case 'violet':
      return '紫罗兰';
    case 'cyan':
      return '青色';
    case 'orange':
      return '橙色';
    default:
      return '石板';
  }
}

export function primaryEntryColor(entry: FamilyEntry, people: ReadonlyArray<FamilyPerson>): string {
  if (entry.people.length > 0) {
    const first = people.find((p: FamilyPerson): boolean => p.id === entry.people[0]);
    if (first !== undefined) {
      return resolveWorkbenchColor(first.color);
    }
  }
  return 'rose';
}

export function entryPeopleSummary(entry: FamilyEntry, people: ReadonlyArray<FamilyPerson>): string {
  if (entry.people.length === 0) {
    return '全家';
  }
  const names: string[] = [];
  for (const id of entry.people) {
    const person = people.find((p: FamilyPerson): boolean => p.id === id);
    if (person !== undefined) {
      names.push(person.name);
    }
  }
  return names.length > 0 ? names.join('、') : '全家';
}
