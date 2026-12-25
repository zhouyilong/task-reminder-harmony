import { describe, expect, it } from '@ohos/hypium';
import { WORKBENCH_MAX_OPEN_APPS, WORKBENCH_PROTOCOL_VERSION } from '../main/ets/common/constants';
import {
  appsInWorkbenchCategory, BUILTIN_WORKBENCH_APPS, BUILTIN_WORKBENCH_CATEGORIES, clientSupportsVersion,
  createBuiltinWorkbenchCatalog, moveWorkbenchFavorite, nextActiveAfterCloseWorkbenchTab, normalizeWorkbenchFavorites,
  normalizeWorkbenchMaxTabs, openWorkbenchTab, pushWorkbenchRecent, REGISTERED_WORKBENCH_APP_KEYS,
  resolveWorkbenchFavorites, searchWorkbenchApps, toggleWorkbenchFavorite, touchWorkbenchTab, trimWorkbenchTabs,
  visibleWorkbenchApps, workbenchCategoryTabs
} from '../main/ets/common/workbenchCatalog';
import {
  resolveWorkbenchColor, resolveWorkbenchIconPath, WORKBENCH_COLORS, WORKBENCH_ICON_KEYS, WORKBENCH_ICON_PATHS
} from '../main/ets/common/workbenchIcons';
import { WorkbenchAppInfo, WorkbenchCategory, WorkbenchCategoryTab } from '../main/ets/models/workbenchModels';

export default function workbenchCatalogTest(): void {
  describe('WorkbenchCatalog', (): void => {
    it('registersFamilyFromProtocol3227', 0, (): void => {
      const apps = createBuiltinWorkbenchCatalog().apps;
      const family = apps[0];
      expect(family.key).assertEqual('family');
      expect(family.name).assertEqual('家庭日历');
      expect(family.category).assertEqual('life');
      expect(family.icon).assertEqual('users');
      expect(family.color).assertEqual('rose');
      expect(family.sortOrder).assertEqual(3);
      expect(family.featured).assertTrue();
      expect(family.minClientVersion).assertEqual('3.2.27');
      expect(visibleWorkbenchApps(apps, REGISTERED_WORKBENCH_APP_KEYS, '3.2.26').length).assertEqual(9);
      expect(searchWorkbenchApps(apps, '共同待办 jtrl')[0].key).assertEqual('family');
      expect(resolveWorkbenchIconPath('users').startsWith('M16 21')).assertTrue();
    });

    it('registersDriveFromProtocol3218', 0, (): void => {
      const apps = createBuiltinWorkbenchCatalog().apps;
      const drive = apps[1];
      expect(drive.key).assertEqual('drive');
      expect(drive.name).assertEqual('微盘');
      expect(drive.category).assertEqual('efficiency');
      expect(drive.icon).assertEqual('folder');
      expect(drive.color).assertEqual('blue');
      expect(drive.sortOrder).assertEqual(4);
      expect(drive.featured).assertTrue();
      expect(drive.minClientVersion).assertEqual('3.2.18');
      expect(visibleWorkbenchApps(apps, REGISTERED_WORKBENCH_APP_KEYS, '3.2.17').length).assertEqual(8);
      expect(searchWorkbenchApps(apps, '聊天文件 wp')[0].key).assertEqual('drive');
      expect(resolveWorkbenchIconPath('folder')).assertEqual(
        'M3 7a2 2 0 0 1 2-2h4l2 2.5h8a2 2 0 0 1 2 2V17a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z');
    });

    it('shows inventory starting with protocol 3.2.9', 0, (): void => {
      const catalog = createBuiltinWorkbenchCatalog();
      const inventory = catalog.apps[2];
      expect(inventory.key).assertEqual('inventory');
      expect(inventory.kind).assertEqual('builtin');
      expect(inventory.name).assertEqual('物品管理');
      expect(inventory.description).assertEqual('东西放在哪、采购与库存，家人一起管理');
      expect(inventory.keywords.join(',')).assertEqual('物品,收纳,采购,购物,补货,找东西,家庭,到期,wpgl,wpsn');
      expect(inventory.category).assertEqual('life');
      expect(inventory.icon).assertEqual('box');
      expect(inventory.color).assertEqual('amber');
      expect(inventory.sortOrder).assertEqual(5);
      expect(inventory.featured).assertTrue();
      expect(inventory.minClientVersion).assertEqual('3.2.9');
      expect(visibleWorkbenchApps(catalog.apps, REGISTERED_WORKBENCH_APP_KEYS, '3.2.8').length).assertEqual(6);
      expect(visibleWorkbenchApps(catalog.apps, REGISTERED_WORKBENCH_APP_KEYS, '3.2.9')[0].key).assertEqual('inventory');
      expect(searchWorkbenchApps(catalog.apps, '家庭 wpsn')[0].key).assertEqual('inventory');
      expect(resolveWorkbenchIconPath('box')).assertEqual('M21 8l-9-5-9 5v8l9 5 9-5V8zM3 8l9 5 9-5M12 13v8');
    });

    it('registersReadingFromProtocol3214', 0, (): void => {
      const apps = createBuiltinWorkbenchCatalog().apps;
      const reading = apps[3];
      expect(reading.key).assertEqual('reading');
      expect(reading.kind).assertEqual('builtin');
      expect(reading.name).assertEqual('阅读成长');
      expect(reading.description).assertEqual('读书计划与每日打卡，可为孩子代管');
      expect(reading.keywords.join(',')).assertEqual('阅读,读书,计划,打卡,孩子,书架,ydcz');
      expect(reading.category).assertEqual('life');
      expect(reading.icon).assertEqual('book');
      expect(reading.color).assertEqual('green');
      expect(reading.sortOrder).assertEqual(6);
      expect(reading.featured).assertTrue();
      expect(reading.minClientVersion).assertEqual('3.2.14');
      expect(visibleWorkbenchApps(apps, REGISTERED_WORKBENCH_APP_KEYS, '3.2.13').length).assertEqual(7);
      expect(searchWorkbenchApps(apps, '孩子 ydcz')[0].key).assertEqual('reading');
    });

    it('matchesTheBuiltinCatalogAndReturnsIndependentCopies', 0, (): void => {
      const catalog = createBuiltinWorkbenchCatalog();
      expect(catalog.catalogVersion).assertEqual(0);
      expect(REGISTERED_WORKBENCH_APP_KEYS.join(','))
        .assertEqual('family,drive,inventory,reading,workday-calc,timestamp,json-format,qr-generate,random-pick,password-gen');
      expect(catalog.categories.map<string>((category: WorkbenchCategory): string => category.key + ':' + category.name).join(','))
        .assertEqual('time:时间日期,dev:开发工具,efficiency:效率,life:生活');
      expect(catalog.apps.length).assertEqual(10);
      expect(catalog.categories.length).assertEqual(4);
      const names = ['工作日计算', '时间戳转换', 'JSON 格式化', '二维码生成', '随机抽签', '密码生成'];
      const categories = ['time', 'dev', 'dev', 'efficiency', 'life', 'dev'];
      const icons = ['calendar-check', 'clock', 'braces', 'qr', 'shuffle', 'key'];
      const colors = ['blue', 'cyan', 'violet', 'green', 'rose', 'orange'];
      const keywords = [
        '工作日,节假日,日期,gzr', 'timestamp,unix,时间,sjc', 'json,格式化,校验,gsh', '二维码,qrcode,ewm',
        '抽签,抽奖,分组,随机,cq', '密码,password,随机,mm'
      ];
      for (let index = 0; index < catalog.categories.length; index++) {
        expect(catalog.categories[index].sortOrder).assertEqual(10 * (index + 1));
      }
      const descriptions = [
        '两个日期间的工作日数，加减 N 个工作日', '秒 / 毫秒时间戳与本地时间互转', '格式化、压缩、校验并定位错误行列',
        '文本或链接生成二维码，一键复制为图片', '从名单抽取若干人，或随机分组', '按长度和字符集生成强密码，不保存'
      ];
      for (let index = 0; index < names.length; index++) {
        const app = catalog.apps[index + 4];
        expect(app.key).assertEqual(REGISTERED_WORKBENCH_APP_KEYS[index + 4]);
        expect(app.name).assertEqual(names[index]);
        expect(app.description).assertEqual(descriptions[index]);
        expect(app.keywords.join(',')).assertEqual(keywords[index]);
        expect(app.category).assertEqual(categories[index]);
        expect(app.icon).assertEqual(icons[index]);
        expect(app.color).assertEqual(colors[index]);
        expect(app.kind).assertEqual('builtin');
        expect(app.minClientVersion).assertEqual('3.2.8');
        expect(app.sortOrder).assertEqual(10 * (index + 1));
        expect(app.featured).assertEqual(index < 4);
        expect(WORKBENCH_ICON_KEYS.includes(app.icon)).assertTrue();
        expect(WORKBENCH_COLORS.includes(app.color)).assertTrue();
      }
      catalog.apps[4].keywords.pop();
      catalog.categories[0].name = '修改';
      expect(BUILTIN_WORKBENCH_APPS[4].keywords.join(',')).assertEqual('工作日,节假日,日期,gzr');
      expect(BUILTIN_WORKBENCH_CATEGORIES[0].name).assertEqual('时间日期');
    });

    it('matchesTheIconKeysAndColorPaletteAndUsesFallbacks', 0, (): void => {
      expect(WORKBENCH_COLORS.join(',')).assertEqual('blue,violet,green,amber,rose,cyan,orange,slate');
      expect(WORKBENCH_ICON_KEYS.join(',')).assertEqual('calendar-check,box,folder,users,clock,braces,qr,shuffle,key,calculator,' +
        'globe,file-text,image,link,ruler,hash,lock,book,chart,note,timer,list,palette,compass,terminal,gift,star');
      for (const key of WORKBENCH_ICON_KEYS) {
        expect(resolveWorkbenchIconPath(key).startsWith('M')).assertTrue();
      }
      expect(resolveWorkbenchIconPath('toString')).assertEqual(WORKBENCH_ICON_PATHS['star']);
      expect(resolveWorkbenchColor('unknown-color')).assertEqual('slate');
      expect(resolveWorkbenchColor('cyan')).assertEqual('cyan');
    });

    it('filtersByRegisteredBuiltinKindAndProtocolVersion', 0, (): void => {
      expect(WORKBENCH_PROTOCOL_VERSION).assertEqual('3.2.27');
      expect(clientSupportsVersion('3.2.8', '3.2.8-beta')).assertTrue();
      expect(clientSupportsVersion('3.2.27', WORKBENCH_PROTOCOL_VERSION)).assertTrue();
      expect(clientSupportsVersion('3.2.28', WORKBENCH_PROTOCOL_VERSION)).assertFalse();
      expect(clientSupportsVersion('3.3.0', '4.0.0')).assertTrue();
      expect(clientSupportsVersion('next', '3.2.8')).assertTrue();
      expect(clientSupportsVersion(undefined, '')).assertTrue();
      const catalog = createBuiltinWorkbenchCatalog();
      catalog.apps[4].kind = 'link';
      catalog.apps[5].minClientVersion = '3.2.28';
      catalog.apps[6].key = 'future-tool';
      expect(visibleWorkbenchApps(catalog.apps.reverse(), REGISTERED_WORKBENCH_APP_KEYS, WORKBENCH_PROTOCOL_VERSION)
        .map<string>((app: WorkbenchAppInfo): string => app.key).join(','))
        .assertEqual('family,drive,inventory,reading,qr-generate,random-pick,password-gen');
    });

    it('organizesCategoriesAndRequiresAllSearchTerms', 0, (): void => {
      const catalog = createBuiltinWorkbenchCatalog();
      catalog.apps[8].category = 'new-category';
      const tabs = workbenchCategoryTabs(catalog.categories.slice().reverse(), catalog.apps);
      expect(tabs.map<string>((tab: WorkbenchCategoryTab): string => tab.key + ':' + tab.count).join(','))
        .assertEqual('all:10,time:1,dev:3,efficiency:2,life:3,other:1');
      expect(appsInWorkbenchCategory(catalog.apps, catalog.categories, 'other')[0].key).assertEqual('random-pick');
      expect(appsInWorkbenchCategory(catalog.apps, catalog.categories, 'all').length).assertEqual(10);
      expect(appsInWorkbenchCategory(catalog.apps, catalog.categories, 'dev').length).assertEqual(3);
      expect(searchWorkbenchApps(catalog.apps, '  JSON   校验 ')[0].key).assertEqual('json-format');
      expect(searchWorkbenchApps(catalog.apps, 'json 时间戳').length).assertEqual(0);
      expect(searchWorkbenchApps(catalog.apps, '   ').length).assertEqual(10);
    });

    it('normalizesAndOrdersFavoritesAndRecentItems', 0, (): void => {
      const catalog = createBuiltinWorkbenchCatalog();
      const favorites: string[] = normalizeWorkbenchFavorites([' timestamp ', '', 'timestamp', 'hidden', 'json-format']);
      expect(favorites.join(',')).assertEqual('timestamp,hidden,json-format');
      expect(resolveWorkbenchFavorites(favorites, catalog.apps).map<string>((app: WorkbenchAppInfo): string => app.key)
        .join(',')).assertEqual('timestamp,json-format');
      expect(toggleWorkbenchFavorite(favorites, 'hidden').join(',')).assertEqual('timestamp,json-format');
      expect(moveWorkbenchFavorite(favorites, 2, 0).join(',')).assertEqual('json-format,timestamp,hidden');
      const many: string[] = [];
      for (let i = 0; i < 20; i++) {
        many.push(i.toString());
      }
      const limited = normalizeWorkbenchFavorites(many);
      expect(limited.length).assertEqual(16);
      expect(toggleWorkbenchFavorite(limited, 'extra').length).assertEqual(16);
      expect(pushWorkbenchRecent(['a', 'b', 'c', 'd', 'e', 'f'], 'g').join(',')).assertEqual('g,a,b,c,d,e');
      expect(pushWorkbenchRecent(['a', 'b', 'c'], 'b').join(',')).assertEqual('b,a,c');
    });

    it('acceptsOnlyIntegerTabLimitsFromOneToSix', 0, (): void => {
      expect(WORKBENCH_MAX_OPEN_APPS).assertEqual(6);
      for (let limit = 1; limit <= 6; limit++) {
        expect(normalizeWorkbenchMaxTabs(limit)).assertEqual(limit);
      }
      expect(normalizeWorkbenchMaxTabs(null)).assertEqual(3);
      expect(normalizeWorkbenchMaxTabs(undefined)).assertEqual(3);
      expect(normalizeWorkbenchMaxTabs(0)).assertEqual(3);
      expect(normalizeWorkbenchMaxTabs(7)).assertEqual(3);
      expect(normalizeWorkbenchMaxTabs(2.5)).assertEqual(3);
      expect(normalizeWorkbenchMaxTabs(Number.NaN)).assertEqual(3);
    });

    it('movesTouchedTabsToTheFrontWithoutDuplicates', 0, (): void => {
      const usage: string[] = ['a', 'b', 'c', 'b'];
      const touched = touchWorkbenchTab(usage, 'b');
      expect(touched.join(',')).assertEqual('b,a,c');
      expect(touchWorkbenchTab(touched, 'd').join(',')).assertEqual('d,b,a,c');
      expect(usage.join(',')).assertEqual('a,b,c,b');
    });

    it('trimsLeastRecentlyUsedTabsWithoutReorderingSurvivors', 0, (): void => {
      const tabs: string[] = ['a', 'b', 'c', 'd', 'e'];
      const usage: string[] = ['d', 'a', 'c', 'e', 'b'];
      expect(trimWorkbenchTabs(tabs, 4, usage).join(',')).assertEqual('a,c,d,e');
      expect(trimWorkbenchTabs(tabs, 2, usage).join(',')).assertEqual('a,d');
      expect(trimWorkbenchTabs(tabs, 2, usage, 'b').join(',')).assertEqual('b,d');
      expect(trimWorkbenchTabs(tabs, 0, usage, 'b').join(',')).assertEqual('b');
      expect(tabs.join(',')).assertEqual('a,b,c,d,e');
    });

    it('evictsUntrackedTabsFirstInOpeningOrder', 0, (): void => {
      const tabs: string[] = ['a', 'b', 'c', 'd'];
      const usage: string[] = ['c', 'a'];
      expect(trimWorkbenchTabs(tabs, 3, usage).join(',')).assertEqual('a,c,d');
      expect(trimWorkbenchTabs(tabs, 2, usage).join(',')).assertEqual('a,c');
      expect(trimWorkbenchTabs(tabs, 2, usage, 'b').join(',')).assertEqual('b,c');
    });

    it('opensTabsWithDefaultOrCustomLimitsAndProtectsTheNewTab', 0, (): void => {
      const tabs: string[] = ['a', 'b', 'c'];
      expect(openWorkbenchTab(tabs, 'b', 1) === tabs).assertTrue();
      expect(openWorkbenchTab(tabs, 'd').join(',')).assertEqual('b,c,d');
      expect(openWorkbenchTab(tabs, 'd', 3, ['a', 'c', 'b']).join(',')).assertEqual('a,c,d');
      expect(openWorkbenchTab(tabs, 'd', 1, ['a', 'c', 'b']).join(',')).assertEqual('d');
      expect(openWorkbenchTab(tabs, 'd', 6).join(',')).assertEqual('a,b,c,d');
    });

    it('selectsTheAdjacentTabWhenClosingTheActiveApp', 0, (): void => {
      const tabs = ['a', 'b', 'c', 'd', 'e', 'f'];
      expect(nextActiveAfterCloseWorkbenchTab(tabs, 'b', 'b')).assertEqual('c');
      expect(nextActiveAfterCloseWorkbenchTab(tabs, 'f', 'f')).assertEqual('e');
      expect(nextActiveAfterCloseWorkbenchTab(tabs, 'a', 'c')).assertEqual('c');
      expect(nextActiveAfterCloseWorkbenchTab(['a'], 'a', 'a')).assertNull();
    });
  });
}
