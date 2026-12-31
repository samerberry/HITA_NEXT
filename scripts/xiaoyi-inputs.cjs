// Generate the array accepted by the on-device plugin's input JSON editor.
// Parameter IDs are assigned by the portal. This file never reads portal credentials.
const { tools } = require('../docs/xiaoyi-study-tools.json');

function inputRows(name) {
  const tool = tools.find(t => t.intentName === name);
  if (!tool) throw new Error('请指定一个小艺工具名');
  return Object.entries(tool.inputs).map(([key, spec], order) => ({
    position: String(order + 1),
    order,
    name: key,
    description: spec.description,
    type: spec.type,
    required: spec.required === true,
    // Business defaults are applied on-device. Leave optional field values unset.
    defaultValue: '',
    method: 'Body',
    subInputInfos: [],
    visible: 0,
    isSensitive: ['title', 'note', 'place', 'teacher', 'courseName'].includes(key) ||
      (key === 'keyword' && name !== 'PrepareSchedule'),
    osUris: false,
    supportEnable: true
  }));
}

if (require.main === module) {
  const name = process.argv[2];
  if (!tools.some(t => t.intentName === name)) {
    console.error('可用工具 ' + tools.map(t => t.intentName).join('、'));
    process.exitCode = 1;
  } else {
    console.log(JSON.stringify(inputRows(name), null, 2));
  }
}

module.exports = { inputRows };
