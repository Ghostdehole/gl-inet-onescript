'use strict';
'require baseclass';
'require session';
'require ui';

const versionKey = 'mt3600be-quickstart-menu-v1';
const preferred = [
    'quickstart', 'status', 'network', 'network_guide', 'quickwifi',
    'mtk', 'services', 'store', 'system'
];

return baseclass.extend({
    async render() {
        const refresh = session.getLocalData(versionKey) !== true;
        if (refresh) {
            // A previously open tab may have saved the early-boot fallback.
            // Wait for any pending load before replacing its cached result.
            if (ui.menu.menu != null)
                await ui.menu.load();
            ui.menu.flushCache();
            ui.menu.menu = null;
        }

        const tree = await ui.menu.load();
        const admin = tree?.children?.admin;
        if (admin) {
            const visible = ui.menu.getChildren(admin).map(node => node.name);
            const ordered = preferred.filter(name => visible.includes(name));
            ordered.push(...visible.filter(name => !preferred.includes(name) && name !== 'logout'));
            if (visible.includes('logout'))
                ordered.push('logout');
            ordered.forEach((name, index) => { admin.children[name].order = index; });
            if (refresh)
                session.setLocalData(versionKey, true);
        }

        return L.require('menu-argon');
    }
});
