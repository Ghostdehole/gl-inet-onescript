const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../hosts-fix/hosts.js'), 'utf8');
const fields = new Map();
const section = {option(type, name) {
    assert.equal(type, form.Value);
    const field = {}; fields.set(name, field); return field;
}};
const form = {GridSection: Symbol(), Value: Symbol(), Map: class {
    constructor(config) { assert.equal(config, 'dhcp'); }
    section(type, name) { assert.equal(type, form.GridSection); assert.equal(name, 'domain'); return section; }
    render() { return fields; }
}};
const validation = process.argv[2] ?
    Function('baseclass', '_', fs.readFileSync(process.argv[2], 'utf8'))({extend: o => o}, s => s) :
    {types: {hostname() { return this.assert(/^[a-z]+\.lan$/.test(this.value)); }}};
const view = Function('view', 'form', '_', 'validation', source)({extend: x => x}, form, x => x, validation);
assert.equal(view.render(), fields);
assert.deepEqual([...fields.keys()], ['name','ip']);
const nameField = fields.get('name');
assert.equal(nameField.rmempty, false);
for (const saved of ['lab.lan nas.lan', ['lab.lan', 'nas.lan']]) {
    let stored = saved;
    const model = {map: {data: {get: () => stored, set: (c, s, k, v) => { stored = v; }}}};
    assert.equal(nameField.load.call(model, 'row1'), 'lab.lan nas.lan');
    nameField.write.call(model, 'row1', 'lab.lan files.lan');
    assert.deepEqual(stored, Array.isArray(saved) ? ['lab.lan', 'files.lan'] : 'lab.lan files.lan');
}
for (const [value, valid] of [['lab.lan nas.lan', true], ['lab.lan', true], ['lab.lan bad/name', false], ['   ', false]])
    assert.equal(nameField.validate('row1', value) === true, valid, value);
assert.deepEqual(fields.get('ip'), {datatype: 'ipaddr("nomask")', rmempty: false});
assert.ok(section.addremove && section.anonymous && section.sortable);
console.log('Hostname view uses native DHCP domain records and IPv4/IPv6 validation.');
