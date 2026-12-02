'use strict';
'require view';
'require form';

return view.extend({
    render() {
        const map = new form.Map('dhcp', _('Hostnames'));
        const records = map.section(form.GridSection, 'domain');
        records.anonymous = true;
        records.addremove = true;
        records.sortable = true;

        const name = records.option(form.Value, 'name', _('Hostname'));
        name.datatype = 'hostname';
        name.rmempty = false;

        const address = records.option(form.Value, 'ip', _('IP address'));
        address.datatype = 'ipaddr("nomask")';
        address.rmempty = false;

        return map.render();
    }
});
