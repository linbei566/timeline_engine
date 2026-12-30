// A presentation of the MoonBit trial. Nothing here scores a guess or edits a route.
const byId = id => document.getElementById(id);
const next = byId('next'), back = byId('back'), reset = byId('reset');
const lock = byId('lock'), choices = byId('choices');
const steps = document.querySelectorAll('.progress li');
let page = 0;
let trial;

function render() {
  const t = JSON.parse(trial(choices.querySelector(':checked').value === 'mango', lock.checked));
  if (!t.worldRestored || t.knownBefore || !t.knownAfter || !t.retained ||
      t.origin !== t.back || t.length !== 7) throw new Error('Trial evidence mismatch');
  const edit = t.changed.map(i => i + 1).join('、');
  const stages = [
    ['出发前', '先猜一次，别偷看未来。', '同桌说，猜中她最爱吃的东西，她就请你喝一瓶冰可乐。先选一个答案，稍后用它验证原结局。', '去 2026 年读胶囊'],
    ['公开墙前', t.fact + '。', '你读到了她十四年前写下的心愿。此时回到过去，教室、时钟和这条记忆，哪些会留下？', '带着记忆回到 2012'],
    ['回拨完成', '教室恢复了，你还记得。', '原答案是「' + t.answer + '」。七步里只允许改第 4 步的答案，读胶囊、回拨、封存和打赌都照旧。', '搜索最少改动'],
    ['重放结算', !t.result ? '答案被锁住了，找不到赢法。' :
      edit ? '只改第 ' + edit + ' 步，换同桌请客。' : '你原本就猜对了，零步改动。',
      !t.result ? '在当前限制下，原答案无法赢得赌约。试试解锁答案，重新搜索。' :
      edit ? '从「' + t.answer + '」改成「' + t.result.answer + '」，其他六步不动。十四年后，你赢回了一瓶冰可乐。' :
      '原来写下的「' + t.answer + '」正好命中。试试选另一个答案，或者锁住第 4 步。',
      '换个答案再试'],
  ];
  const [stamp, title, line, action] = stages[page];
  const clock = [t.origin, t.future, t.back, t.finish][page];
  const proof = ['出发时还不知道答案', '观察成功 · 未消耗时间', '时钟、世界与起点相同',
    t.result ? t.changed.length + ' 处改动 · 重放通过' : '搜索完成 · 无解'][page];
  byId('title').textContent = title;
  byId('stamp').textContent = clock.slice(0, 10) + '  /  ' + stamp;
  byId('line').textContent = line;
  byId('clock').textContent = clock;
  byId('memory').textContent = page === 0 ? '尚未读过胶囊' : '最爱吃芒果干';
  byId('proof').textContent = proof;
  choices.hidden = page !== 0;
  lock.parentElement.hidden = page !== 2;
  const result = byId('result');
  const payer = won => won ? '同桌请客' : '我请客';
  result.hidden = page !== 3;
  result.textContent = '原结局 · ' + payer(t.won) + '　→　' +
    (t.result ? '重放 · ' + payer(t.result.won) : '第 4 步已锁定');
  const detail = document.createElement('small');
  detail.textContent = t.length + ' 步原路径 · 搜索尝试 ' + t.attempted + ' 次操作 · ' +
    (t.locked ? '全部锁定' : '仅第 4 步可改');
  result.append(detail);
  next.textContent = action;
  back.hidden = page === 0;
  back.textContent = page === 3 ? '修改限制' : '上一步';
  steps.forEach((el, i) => {
    if (page === i) el.setAttribute('aria-current', 'step');
    else el.removeAttribute('aria-current');
    el.classList.toggle('done', i < page);
    el.querySelector('b').textContent = i < page ? '✓' : String(i + 1);
  });
}

function show(index) {
  page = index;
  try {
    render();
    reset.disabled = next.disabled = false;
  } catch {
    byId('title').textContent = '引擎未能完成核对';
    byId('line').textContent = '请重新加载页面，或在源码根目录运行 moon run cmd/capsule --target js。';
    next.hidden = back.hidden = choices.hidden = lock.parentElement.hidden = byId('result').hidden = true;
    byId('proof').textContent = '未完成';
    reset.disabled = false;
    reset.onclick = () => location.reload();
  }
}
function restart() {
  choices.querySelector('[value="melon"]').checked = true;
  lock.checked = false;
  show(0);
}
next.onclick = () => {
  if (page === 3) lock.checked = false;
  show((page + 1) % 4);
};
back.onclick = () => show(Math.max(0, page - 1));
reset.onclick = restart;
import('./gen/capsule.js').then(mod => {
  trial = mod.capsule_trial;
  restart();
}).catch(() => show(0));
