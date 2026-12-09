'use strict';

let davPending = false;
let davStatusTicket = 0;

function describeSync(status) {
  if (status.Running) return t('正在同步…', 'Syncing…');
  if (status.Error) return t('上次同步失败 · ', 'Last sync failed · ') + status.Error;
  const r = status.Result;
  if (!r.Completed) return t('尚未同步', 'No sync yet');
  const date = new Date(r.Completed).toLocaleString(loc());
  const text = t(
    date +
      ' · 新增 ' +
      fmt(r.Added) +
      ' 条记录，下载 ' +
      r.Downloaded +
      ' 个文件，上传 ' +
      r.Uploaded +
      ' 个文件。',
    date +
      ' · Added ' +
      fmt(r.Added) +
      ' records, downloaded ' +
      r.Downloaded +
      ' files, uploaded ' +
      r.Uploaded +
      ' files.',
  );
  return (
    text +
    (r.Unreadable
      ? t(
          ' 有 ' + r.Unreadable + ' 个文件校验失败，已跳过。',
          ' Skipped ' + r.Unreadable + ' unreadable files.',
        )
      : '')
  );
}

function paintWebDAVStatus() {
  if (!$('dav-status')) return;
  const busy = davPending || state.SyncStatus.Running;
  const status = $('dav-status');
  status.textContent = describeSync(state.SyncStatus);
  status.className = state.SyncStatus.Error || state.SyncStatus.Result.Unreadable ? 'note err' : 'note';
  for (const control of $('content').querySelectorAll('[data-dav-action]')) control.disabled = busy;
  const now = $('dav-now');
  if (now)
    now.textContent = state.SyncStatus.Running ? t('正在同步…', 'Syncing…') : t('立即同步', 'Sync now');
}

async function onWebDAVStatus() {
  const id = ++davStatusTicket;
  const next = await api.State();
  if (id !== davStatusTicket) return;
  state = next;
  if (view === 'webdav') paintWebDAVStatus();
  else if (
    !state.SyncStatus.Running &&
    (view === 'overview' || (view === 'records' && document.activeElement?.type !== 'search'))
  )
    await render();
}

async function davAction(action) {
  if (davPending) return;
  davPending = true;
  notice('');
  paintWebDAVStatus();
  try {
    await action();
  } finally {
    state = await api.State();
    davPending = false;
    if (view === 'webdav') paintWebDAVStatus();
  }
}

function showWebDAV() {
  const a = state.WebDAV;
  const configured = !!a.Server;
  const server = el('input', {
    type: 'url',
    value: a.Server,
    required: true,
    placeholder: 'https://dav.example.com/',
    spellcheck: false,
  });
  const username = el('input', { value: a.Username, autoComplete: 'off', spellcheck: false });
  const password = el('input', {
    type: 'password',
    autoComplete: 'off',
    placeholder: configured
      ? t('相同账号可留空', 'Leave blank for the saved account')
      : t('应用密码', 'App password'),
  });
  const folder = el('input', { value: a.Folder, placeholder: 'TokenScope', spellcheck: false });
  const field = (name, input) => el('label', { className: 'field' }, name, input);
  const test = el(
    'button',
    { type: 'submit', className: 'primary', 'data-dav-action': '' },
    t('测试并保存', 'Test & save'),
  );
  const form = el(
    'form',
    {
      onsubmit: (e) => {
        e.preventDefault();
        task(() =>
          davAction(async () => {
            await api.ConnectWebDAV(server.value, folder.value, username.value, password.value);
            password.value = '';
            state = await api.State();
            if (view === 'webdav') {
              showWebDAV();
              notice(t('连接成功，配置已保存。', 'Connection verified and saved.'));
            }
          }),
        );
      },
    },
    box(
      'dav-fields',
      field(t('服务器地址', 'Server URL'), server),
      field(t('同步文件夹', 'Sync folder'), folder),
      field(t('用户名', 'Username'), username),
      field(t('密码', 'Password'), password),
    ),
    note(
      t(
        '所有设备使用同一个服务器和文件夹。密码由当前 Windows 用户的 DPAPI 加密保存。',
        'Use the same server and folder on every device. Windows DPAPI protects the saved password for your user account.',
      ),
    ),
    box('actions section', test),
  );
  const account = panel(heading(t('WebDAV 账号', 'WebDAV account')), form);
  const status = el('p', { id: 'dav-status', role: 'status' });
  const modes = [
    [0, t('手动', 'Manual')],
    ...[5, 10, 30, 60].map((n) => [n, t('每 ' + n + ' 分钟', 'Every ' + n + ' min')]),
    ...[3, 5, 12, 24].map((n) => [n * 60, t('每 ' + n + ' 小时', 'Every ' + n + ' hours')]),
  ];
  const interval = select(
    modes,
    String(a.Minutes),
    (v) =>
      davAction(async () => {
        try {
          await api.WebDAVInterval(Number(v));
          state = await api.State();
        } finally {
          interval.value = String(state.WebDAV.Minutes);
        }
      }),
    t('同步频率', 'Sync frequency'),
  );
  interval.setAttribute('data-dav-action', '');
  const now = btn(t('立即同步', 'Sync now'), () => davAction(() => api.SyncWebDAV()), 'primary');
  now.id = 'dav-now';
  now.setAttribute('data-dav-action', '');
  const mode = panel(
    heading(t('同步方式', 'Sync mode'), now),
    setting(
      t('同步频率', 'Sync frequency'),
      t(
        '自动模式在启动时同步一次，随后按所选间隔同步。',
        'Automatic sync runs at launch and then at the selected interval.',
      ),
      interval,
    ),
    status,
    note(
      t(
        '同步包含用量、模型、费用、账户标签和日志路径。对话正文、价格表与预算保存在本机。',
        'Sync shares usage, models, costs, account labels and log paths. Conversation text, prices and budgets stay local.',
      ),
    ),
  );
  if (configured) {
    const remove = btn(t('移除账号', 'Remove account'), () => {
      confirmBox.hidden = false;
      remove.hidden = true;
    });
    remove.setAttribute('data-dav-action', '');
    const confirmBox = box(
      'actions section',
      t('移除本机的同步配置？', 'Remove sync settings from this device?'),
      btn(t('取消', 'Cancel'), () => {
        confirmBox.hidden = true;
        remove.hidden = false;
      }),
      btn(t('确认移除', 'Confirm removal'), () =>
        davAction(async () => {
          await api.DisconnectWebDAV();
          state = await api.State();
          if (view === 'webdav') {
            showWebDAV();
            notice(t('已移除同步账号。', 'Sync account removed.'));
          }
        }),
      ),
    );
    confirmBox.hidden = true;
    form.lastChild.append(remove);
    account.append(confirmBox);
  }
  $('content').replaceChildren(account, configured ? box('section', mode) : status);
  paintWebDAVStatus();
}
