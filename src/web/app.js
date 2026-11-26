(() => {
  const ui = {
    apps: [],
    selectedIds: new Set(),
    activeCategory: 'All',
    filterText: '',
    logTotal: 0,
    logOpen: false,
    isInstalling: false,
    isRefreshing: false,
    catalogPacks: [],
    addSelectedMap: new Map(), // id -> { id, name, category }
    wingetSearchToken: 0,
    gitHubSearchToken: 0,
    snapshotApps: [],
    snapshotSelectedMap: new Map(),
    connectionFailures: 0,
    removing: false,
    waitingForSearch: false,
    waitingForGitHubSearch: false,
    waitingForSnapshot: false,
    wingetResults: [],
    wingetSearchError: '',
    wingetSearchQuery: '',
    gitHubResults: [],
    gitHubSearchError: '',
    gitHubSearchQuery: ''
  };

  const sessionToken = (document.querySelector('meta[name="resurrect-session-token"]') || {}).content || '';

  const els = {
    statTotal: document.getElementById('statTotal'),
    statInstalled: document.getElementById('statInstalled'),
    statUpdatesWrap: document.getElementById('statUpdatesWrap'),
    statUpdates: document.getElementById('statUpdates'),
    statReady: document.getElementById('statReady'),
    themeToggleBtn: document.getElementById('themeToggleBtn'),
    importProfileBtn: document.getElementById('importProfileBtn'),
    exportProfileBtn: document.getElementById('exportProfileBtn'),
    importFileInput: document.getElementById('importFileInput'),
    openAddModalBtn: document.getElementById('openAddModalBtn'),
    openSnapshotModalBtn: document.getElementById('openSnapshotModalBtn'),
    selectMissingBtn: document.getElementById('selectMissingBtn'),
    selectUpdatesBtn: document.getElementById('selectUpdatesBtn'),
    selectAllBtn: document.getElementById('selectAllBtn'),
    deselectAllBtn: document.getElementById('deselectAllBtn'),
    refreshBtn: document.getElementById('refreshBtn'),
    removeSelectedBtn: document.getElementById('removeSelectedBtn'),
    retryFailedBtn: document.getElementById('retryFailedBtn'),
    installBtn: document.getElementById('installBtn'),
    categoryPills: document.getElementById('categoryPills'),
    listFilterInput: document.getElementById('listFilterInput'),
    progressBanner: document.getElementById('progressBanner'),
    progressCounter: document.getElementById('progressCounter'),
    progressAppName: document.getElementById('progressAppName'),
    progressLabel: document.getElementById('progressLabel'),
    progressFill: document.getElementById('progressFill'),
    cancelInstallBtn: document.getElementById('cancelInstallBtn'),
    headerCheck: document.getElementById('headerCheck'),
    appTableBody: document.getElementById('appTableBody'),
    emptyState: document.getElementById('emptyState'),
    emptyAddBtn: document.getElementById('emptyAddBtn'),
    logToggle: document.getElementById('logToggle'),
    logToggleLabel: document.getElementById('logToggleLabel'),
    logBody: document.getElementById('logBody'),
    statusDot: document.getElementById('statusDot'),
    statusMessage: document.getElementById('statusMessage'),
    connectionBanner: document.getElementById('connectionBanner'),
    quitBtn: document.getElementById('quitBtn'),
    addModal: document.getElementById('addModal'),
    packsContainer: document.getElementById('packsContainer'),
    wingetSearchForm: document.getElementById('wingetSearchForm'),
    wingetSearchInput: document.getElementById('wingetSearchInput'),
    wingetSearchBtn: document.getElementById('wingetSearchBtn'),
    wingetSearchStatus: document.getElementById('wingetSearchStatus'),
    wingetSearchBody: document.getElementById('wingetSearchBody'),
    githubSearchForm: document.getElementById('githubSearchForm'),
    githubSearchInput: document.getElementById('githubSearchInput'),
    githubSearchBtn: document.getElementById('githubSearchBtn'),
    githubSearchStatus: document.getElementById('githubSearchStatus'),
    githubSearchBody: document.getElementById('githubSearchBody'),
    customCliForm: document.getElementById('customCliForm'),
    customNameInput: document.getElementById('customNameInput'),
    customTypeSelect: document.getElementById('customTypeSelect'),
    customIdLabel: document.getElementById('customIdLabel'),
    customIdInput: document.getElementById('customIdInput'),
    customCategoryInput: document.getElementById('customCategoryInput'),
    customInstallCmdWrap: document.getElementById('customInstallCmdWrap'),
    customInstallCmdInput: document.getElementById('customInstallCmdInput'),
    customCheckCmdInput: document.getElementById('customCheckCmdInput'),
    addModalSelectionInfo: document.getElementById('addModalSelectionInfo'),
    confirmAddSelectedBtn: document.getElementById('confirmAddSelectedBtn'),
    snapshotModal: document.getElementById('snapshotModal'),
    snapshotFilterInput: document.getElementById('snapshotFilterInput'),
    snapshotRescanBtn: document.getElementById('snapshotRescanBtn'),
    snapshotStatus: document.getElementById('snapshotStatus'),
    snapshotBody: document.getElementById('snapshotBody'),
    snapshotSelectionInfo: document.getElementById('snapshotSelectionInfo'),
    confirmSnapshotAddBtn: document.getElementById('confirmSnapshotAddBtn'),
    toastContainer: document.getElementById('toastContainer')
  };

  function showToast(msg) {
    const t = document.createElement('div');
    t.className = 'toast';
    t.textContent = msg;
    els.toastContainer.appendChild(t);
    setTimeout(() => t.remove(), 3500);
  }

  function confirmScriptEntries(ids) {
    const scripts = ui.apps.filter(a => ids.indexOf(a.id) !== -1 && a.type === 'script');
    if (scripts.length === 0) return true;
    const names = scripts.map(a => a.name || a.id).join(', ');
    return confirm(
      `${scripts.length} selected app(s) will run custom PowerShell commands: ${names}\n\n` +
      'Only continue if you trust the saved commands. Install anyway?'
    );
  }

  async function api(url, options = {}) {
    const headers = Object.assign(
      { 'Content-Type': 'application/json', 'X-Resurrect-Token': sessionToken },
      options.headers || {}
    );
    const res = await fetch(url, { ...options, headers });
    if (!res.ok) {
      let errMsg = `Request failed (${res.status})`;
      try {
        const data = await res.json();
        if (data && data.error) errMsg = data.error;
      } catch {}
      throw new Error(errMsg);
    }
    return res.json();
  }

  function applyTheme(theme) {
    document.documentElement.setAttribute('data-theme', theme);
    localStorage.setItem('resurrect-theme', theme);
    els.themeToggleBtn.textContent = theme === 'dark' ? '🌙' : '☀️';
  }
  applyTheme(localStorage.getItem('resurrect-theme') || 'dark');

  els.themeToggleBtn.addEventListener('click', () => {
    const cur = document.documentElement.getAttribute('data-theme');
    applyTheme(cur === 'dark' ? 'light' : 'dark');
  });

  function getFilteredApps() {
    const q = ui.filterText.trim().toLowerCase();
    return ui.apps.filter(a => {
      const catMatch = ui.activeCategory === 'All' || (a.category || 'General') === ui.activeCategory;
      const textMatch = !q || String(a.name || '').toLowerCase().includes(q) || String(a.id || '').toLowerCase().includes(q);
      return catMatch && textMatch;
    });
  }

  function formatStatusBadge(app) {
    switch (app.status) {
      case 'Installed': return '<span class="status-badge status-Installed">✓ Installed</span>';
      case 'Done': return '<span class="status-badge status-Done">✓ Done</span>';
      case 'UpdateAvailable':
        return `<span class="status-badge status-UpdateAvailable">↑ Update ${escapeHtml(app.availableVersion || '')}</span>`;
      case 'Queued': return '<span class="status-badge status-Queued">⏳ Queued</span>';
      case 'Installing': return '<span class="status-badge status-Installing">⬇ Installing</span>';
      case 'Failed':
        return `<span class="status-badge status-Failed">✕ Failed</span>${app.errorHint ? `<span class="error-hint">${escapeHtml(app.errorHint)}</span>` : ''}`;
      default: return '<span class="status-badge status-Ready">Ready</span>';
    }
  }

  function escapeHtml(str) {
    return String(str)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function asArray(value) {
    if (Array.isArray(value)) return value;
    if (value && typeof value === 'object') return [value];
    return [];
  }

  function showError(err) {
    showToast((err && err.message) || 'Request failed. Check the log for details.');
  }

  function renderCategories() {
    const cats = ['All'];
    ui.apps.forEach(a => {
      const c = a.category || 'General';
      if (!cats.includes(c)) cats.push(c);
    });
    if (!cats.includes(ui.activeCategory)) ui.activeCategory = 'All';

    els.categoryPills.innerHTML = cats.map(c =>
      `<button class="cat-pill ${c === ui.activeCategory ? 'active' : ''}" data-cat="${escapeHtml(c)}">${escapeHtml(c)}</button>`
    ).join('');
  }

  function renderAppTable() {
    const visible = getFilteredApps();
    els.emptyState.hidden = visible.length > 0;

    els.appTableBody.innerHTML = visible.map(app => {
      const checked = ui.selectedIds.has(app.id) ? 'checked' : '';
      const typeBadge = app.type && app.type !== 'winget'
        ? `<span class="type-badge">${escapeHtml(app.type)}</span>`
        : '';
      return `
        <tr>
          <td class="col-check">
            <input type="checkbox" class="row-check" data-id="${escapeHtml(app.id)}" ${checked} ${ui.isInstalling ? 'disabled' : ''} />
          </td>
          <td class="app-name">${escapeHtml(app.name)}</td>
          <td><span class="cat-tag">${escapeHtml(app.category || 'General')}</span></td>
          <td class="app-id">${typeBadge}${escapeHtml(app.id)}</td>
          <td>${formatStatusBadge(app)}</td>
        </tr>
      `;
    }).join('');

    const allVisibleChecked = visible.length > 0 && visible.every(a => ui.selectedIds.has(a.id));
    els.headerCheck.checked = allVisibleChecked;
    els.headerCheck.disabled = ui.isInstalling || visible.length === 0;

    updateStatsAndButtons();
  }

  function updateStatsAndButtons() {
    const total = ui.apps.length;
    const installed = ui.apps.filter(a => a.status === 'Installed' || a.status === 'Done').length;
    const updates = ui.apps.filter(a => a.status === 'UpdateAvailable').length;
    const ready = ui.apps.filter(a => a.status === 'Ready').length;
    const failed = ui.apps.filter(a => a.status === 'Failed').length;

    els.statTotal.textContent = total;
    els.statInstalled.textContent = installed;
    els.statUpdates.textContent = updates;
    els.statUpdatesWrap.hidden = updates === 0;
    els.statReady.textContent = ready;

    els.selectUpdatesBtn.hidden = updates === 0;
    els.retryFailedBtn.hidden = failed === 0 || ui.isInstalling;

    const selectedCount = ui.selectedIds.size;
    const busy = ui.isInstalling || ui.removing;
    els.installBtn.textContent = `Install Selected (${selectedCount})`;
    els.installBtn.disabled = busy || selectedCount === 0;
    els.removeSelectedBtn.disabled = busy || selectedCount === 0;
    els.openAddModalBtn.disabled = busy;
    els.openSnapshotModalBtn.disabled = busy;
    els.refreshBtn.disabled = busy || ui.isRefreshing;
    els.selectMissingBtn.disabled = busy;
    els.selectUpdatesBtn.disabled = busy;
    els.selectAllBtn.disabled = busy;
    els.deselectAllBtn.disabled = busy;
  }

  let initialAutoSelected = false;

  async function pollState() {
    try {
      const data = await api(`/api/state?since=${ui.logTotal}`);
      ui.connectionFailures = 0;
      if (els.connectionBanner) els.connectionBanner.hidden = true;

      ui.apps = asArray(data.apps);
      ui.isInstalling = !!data.isInstalling;
      ui.isRefreshing = !!data.isRefreshing;

      // Auto-select Ready apps after the first status check completes
      if (!initialAutoSelected && data.initialRefreshDone && ui.apps.length > 0) {
        ui.apps.filter(a => a.status === 'Ready').forEach(a => ui.selectedIds.add(a.id));
        initialAutoSelected = true;
      }

      const validIds = new Set(ui.apps.map(a => a.id));
      for (const id of Array.from(ui.selectedIds)) {
        if (!validIds.has(id)) ui.selectedIds.delete(id);
      }

      const logs = asArray(data.logs);
      if (logs.length > 0) {
        els.logBody.textContent += logs.join('\n') + '\n';
        els.logBody.scrollTop = els.logBody.scrollHeight;
      }
      ui.logTotal = Number(data.logTotal) || ui.logTotal;

      els.statusMessage.textContent = String(data.statusMessage || 'Ready.');
      els.statusDot.classList.toggle('busy', ui.isInstalling || ui.isRefreshing);

      if (ui.isInstalling) {
        els.progressBanner.hidden = false;
        els.progressCounter.textContent = `${data.batchIndex || 1} of ${data.batchTotal || 1}`;
        els.progressAppName.textContent = data.currentAppName || 'Working...';
        els.progressLabel.textContent = data.currentLabel || '';
        els.progressFill.style.width = `${data.currentPercent || 0}%`;
        els.cancelInstallBtn.disabled = !!data.cancelRequested;
      } else {
        els.progressBanner.hidden = true;
      }

      let wingetCompleted = false;
      if (!data.isSearching && ui.waitingForSearch && data.searchToken === ui.wingetSearchToken) {
        ui.waitingForSearch = false;
        els.wingetSearchBtn.disabled = false;
        ui.wingetResults = asArray(data.searchResults);
        ui.wingetSearchError = String(data.searchError || '');
        ui.wingetSearchQuery = String(data.searchQuery || '');
        wingetCompleted = true;
      }
      if (wingetCompleted && !els.addModal.hidden) {
        renderWingetSearchResults(ui.wingetResults, ui.wingetSearchError, ui.wingetSearchQuery);
      }

      let gitHubCompleted = false;
      if (!data.isGitHubSearching && ui.waitingForGitHubSearch && data.gitHubToken === ui.gitHubSearchToken) {
        ui.waitingForGitHubSearch = false;
        els.githubSearchBtn.disabled = false;
        ui.gitHubResults = asArray(data.gitHubResults);
        ui.gitHubSearchError = String(data.gitHubError || '');
        ui.gitHubSearchQuery = String(data.gitHubQuery || '');
        gitHubCompleted = true;
      }
      if (gitHubCompleted && !els.addModal.hidden) {
        renderGitHubSearchResults(ui.gitHubResults, ui.gitHubSearchError, ui.gitHubSearchQuery);
      }

      if (!data.isSnapshotting && ui.waitingForSnapshot) {
        ui.waitingForSnapshot = false;
        els.snapshotRescanBtn.disabled = false;
        ui.snapshotApps = asArray(data.snapshotResults);
        ui.snapshotError = String(data.snapshotError || '');
        if (!els.snapshotModal.hidden) renderSnapshotResults(ui.snapshotError);
      }

      renderCategories();
      renderAppTable();
    } catch (err) {
      ui.connectionFailures += 1;
      if (ui.connectionFailures >= 3 && els.connectionBanner) {
        els.connectionBanner.hidden = false;
        els.connectionBanner.textContent = 'Connection lost. Restart Resurrect to continue.';
      }
    } finally {
      const fast = ui.isInstalling || ui.waitingForSearch || ui.waitingForGitHubSearch || ui.waitingForSnapshot;
      setTimeout(pollState, fast ? 300 : (ui.connectionFailures ? 2000 : 1000));
    }
  }

  // Event Listeners: Filters & Selection
  els.categoryPills.addEventListener('click', e => {
    const btn = e.target.closest('.cat-pill');
    if (!btn) return;
    ui.activeCategory = btn.dataset.cat;
    renderCategories();
    renderAppTable();
  });

  els.listFilterInput.addEventListener('input', e => {
    ui.filterText = e.target.value;
    renderAppTable();
  });

  els.appTableBody.addEventListener('change', e => {
    const cb = e.target.closest('.row-check');
    if (!cb) return;
    if (cb.checked) ui.selectedIds.add(cb.dataset.id);
    else ui.selectedIds.delete(cb.dataset.id);
    renderAppTable();
  });

  els.headerCheck.addEventListener('change', e => {
    const visible = getFilteredApps();
    visible.forEach(a => {
      if (e.target.checked) ui.selectedIds.add(a.id);
      else ui.selectedIds.delete(a.id);
    });
    renderAppTable();
  });

  els.selectMissingBtn.addEventListener('click', () => {
    ui.selectedIds.clear();
    ui.apps.filter(a => a.status === 'Ready' || a.status === 'Failed').forEach(a => ui.selectedIds.add(a.id));
    renderAppTable();
  });

  els.selectUpdatesBtn.addEventListener('click', () => {
    ui.selectedIds.clear();
    ui.apps.filter(a => a.status === 'UpdateAvailable').forEach(a => ui.selectedIds.add(a.id));
    renderAppTable();
  });

  els.selectAllBtn.addEventListener('click', () => {
    getFilteredApps().forEach(a => ui.selectedIds.add(a.id));
    renderAppTable();
  });

  els.deselectAllBtn.addEventListener('click', () => {
    ui.selectedIds.clear();
    renderAppTable();
  });

  // Actions: Refresh, Install, Cancel, Retry, Remove
  els.refreshBtn.addEventListener('click', async () => {
    if (ui.isRefreshing) return;
    ui.isRefreshing = true;
    renderAppTable();
    try {
      await api('/api/refresh', { method: 'POST' });
    } catch (err) {
      showError(err);
      ui.isRefreshing = false;
      renderAppTable();
    }
  });

  els.installBtn.addEventListener('click', async () => {
    const ids = Array.from(ui.selectedIds);
    if (ids.length === 0 || ui.isInstalling) return;
    if (!confirmScriptEntries(ids)) return;
    ui.isInstalling = true;
    renderAppTable();
    try {
      await api('/api/install', { method: 'POST', body: JSON.stringify({ ids, mode: 'install' }) });
      showToast(`Started batch for ${ids.length} app(s).`);
    } catch (err) {
      ui.isInstalling = false;
      renderAppTable();
      showError(err);
    }
  });

  els.retryFailedBtn.addEventListener('click', async () => {
    const ids = ui.apps.filter(a => a.status === 'Failed').map(a => a.id);
    if (ids.length === 0 || ui.isInstalling) return;
    if (!confirmScriptEntries(ids)) return;
    ui.isInstalling = true;
    renderAppTable();
    try {
      await api('/api/install', { method: 'POST', body: JSON.stringify({ ids, mode: 'install' }) });
      showToast(`Retrying ${ids.length} failed app(s).`);
    } catch (err) {
      ui.isInstalling = false;
      renderAppTable();
      showError(err);
    }
  });

  els.cancelInstallBtn.addEventListener('click', async () => {
    try {
      await api('/api/install/cancel', { method: 'POST' });
      showToast('Cancelling after current app finishes...');
    } catch (err) {
      showError(err);
    }
  });

  els.removeSelectedBtn.addEventListener('click', async () => {
    const ids = Array.from(ui.selectedIds);
    if (ids.length === 0 || ui.removing) return;
    if (!confirm(`Remove ${ids.length} app(s) from your Resurrect list?`)) return;
    ui.removing = true;
    renderAppTable();
    try {
      await api('/api/apps/remove', { method: 'POST', body: JSON.stringify({ ids }) });
      ids.forEach(id => ui.selectedIds.delete(id));
      showToast(`Removed ${ids.length} app(s) from your list.`);
    } catch (err) {
      showError(err);
    } finally {
      ui.removing = false;
      renderAppTable();
    }
  });

  // Log Drawer
  els.logToggle.addEventListener('click', () => {
    ui.logOpen = !ui.logOpen;
    els.logBody.hidden = !ui.logOpen;
    els.logToggle.setAttribute('aria-expanded', String(ui.logOpen));
    els.logToggleLabel.textContent = ui.logOpen ? '▼ Hide Logs' : '▲ Show Logs';
  });

  // Import / Export Profile
  els.exportProfileBtn.addEventListener('click', () => {
    const payload = ui.apps.map(a => {
      const obj = { id: a.id, name: a.name };
      if (a.category && a.category !== 'General') obj.category = a.category;
      if (a.type && a.type !== 'winget') obj.type = a.type;
      if (a.installCommand) obj.installCommand = a.installCommand;
      if (a.checkCommand) obj.checkCommand = a.checkCommand;
      return obj;
    });
    const blob = new Blob([JSON.stringify(payload, null, 2)], { type: 'application/json' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = 'resurrect-profile.json';
    a.click();
    URL.revokeObjectURL(a.href);
  });

  els.importProfileBtn.addEventListener('click', () => els.importFileInput.click());
  els.importFileInput.addEventListener('change', async e => {
    const file = e.target.files[0];
    e.target.value = '';
    if (!file) return;
    try {
      const parsed = JSON.parse(await file.text());
      if (!Array.isArray(parsed)) throw new Error('Profile JSON must be an array.');
      const res = await api('/api/apps/add', { method: 'POST', body: JSON.stringify({ apps: parsed }) });
      showToast(`Imported ${res.added} new app(s) (${res.skipped} already in list).`);
    } catch (err) {
      showToast(`Import error: ${err.message}`);
    }
  });

  // Modals: focus handling, close buttons & tabs
  let lastFocusedBeforeModal = null;

  function openModal(id) {
    const modal = document.getElementById(id);
    lastFocusedBeforeModal = document.activeElement;
    modal.hidden = false;
    const focusable = modal.querySelector('button, input:not([type="hidden"]), select, textarea, [tabindex]:not([tabindex="-1"])');
    if (focusable) focusable.focus();
  }

  function closeModal(id) {
    const modal = document.getElementById(id);
    if (!modal || modal.hidden) return;
    modal.hidden = true;
    if (id === 'addModal') {
      ui.waitingForSearch = false;
      ui.waitingForGitHubSearch = false;
      els.wingetSearchBtn.disabled = false;
      els.githubSearchBtn.disabled = false;
    } else if (id === 'snapshotModal') {
      ui.waitingForSnapshot = false;
      els.snapshotRescanBtn.disabled = false;
    }
    if (lastFocusedBeforeModal && typeof lastFocusedBeforeModal.focus === 'function') {
      lastFocusedBeforeModal.focus();
    }
    lastFocusedBeforeModal = null;
  }

  document.querySelectorAll('[data-close]').forEach(btn => {
    btn.addEventListener('click', () => closeModal(btn.dataset.close));
  });

  document.addEventListener('keydown', e => {
    const modal = !els.addModal.hidden ? els.addModal : (!els.snapshotModal.hidden ? els.snapshotModal : null);
    if (!modal) return;
    if (e.key === 'Escape') {
      closeModal(modal.id);
      return;
    }
    if (e.key !== 'Tab') return;
    const focusables = Array.from(modal.querySelectorAll(
      'button:not([disabled]), input:not([disabled]):not([type="hidden"]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])'
    )).filter(el => el.getClientRects().length > 0);
    if (focusables.length === 0) return;
    const first = focusables[0];
    const last = focusables[focusables.length - 1];
    if (e.shiftKey && document.activeElement === first) {
      e.preventDefault();
      last.focus();
    } else if (!e.shiftKey && document.activeElement === last) {
      e.preventDefault();
      first.focus();
    }
  });

  document.querySelectorAll('.tab').forEach(tab => {
    tab.addEventListener('click', () => {
      document.querySelectorAll('.tab').forEach(t => {
        t.classList.remove('active');
        t.setAttribute('aria-selected', 'false');
      });
      document.querySelectorAll('.tab-panel').forEach(p => p.classList.remove('active'));
      tab.classList.add('active');
      tab.setAttribute('aria-selected', 'true');
      const map = { packs: 'tabPacks', search: 'tabSearch', github: 'tabGithub', custom: 'tabCustom' };
      document.getElementById(map[tab.dataset.tab]).classList.add('active');
    });
  });

  els.githubSearchForm.addEventListener('submit', async e => {
    e.preventDefault();
    const q = els.githubSearchInput.value.trim();
    if (!q) return;
    const token = ++ui.gitHubSearchToken;
    ui.waitingForGitHubSearch = true;
    els.githubSearchBtn.disabled = true;
    els.githubSearchStatus.textContent = `Searching GitHub for "${q}"...`;
    els.githubSearchBody.innerHTML = '';
    try {
      await api('/api/github/search', { method: 'POST', body: JSON.stringify({ query: q, token }) });
    } catch (err) {
      if (ui.gitHubSearchToken === token) {
        ui.waitingForGitHubSearch = false;
        els.githubSearchBtn.disabled = false;
        els.githubSearchStatus.textContent = `GitHub search failed: ${(err && err.message) || err}`;
      }
    }
  });

  function renderGitHubSearchResults(rows, err, query) {
    if (err) {
      els.githubSearchStatus.textContent = `GitHub search failed: ${err}`;
      return;
    }
    if (!rows || rows.length === 0) {
      els.githubSearchStatus.textContent = `No repositories found for "${query}".`;
      return;
    }
    els.githubSearchStatus.textContent = `Found ${rows.length} repo(s). Check any you want Resurrect to install from GitHub Releases.`;
    const existingIds = new Set(ui.apps.map(a => a.id.toLowerCase()));

    els.githubSearchBody.innerHTML = rows.map(r => {
      const id = String(r.Id || '');
      const name = String(r.Name || id);
      const already = existingIds.has(id.toLowerCase());
      const checked = ui.addSelectedMap.has(id) ? 'checked' : '';
      const starCount = Number(r.Stars) || 0;
      const stars = starCount >= 1000 ? `${(starCount / 1000).toFixed(1)}k` : `${starCount}`;
      return `
        <tr>
          <td class="col-check">
            <input type="checkbox" class="gh-cb"
                   data-id="${escapeHtml(id)}"
                   data-name="${escapeHtml(name)}"
                   ${already ? 'disabled checked' : checked} />
          </td>
          <td>
            <div class="app-name">${escapeHtml(name)}</div>
            <div class="muted-line">${escapeHtml(String(r.Description || '').slice(0, 90))}</div>
          </td>
          <td class="app-id">${escapeHtml(id)}</td>
          <td>★ ${stars}</td>
        </tr>
      `;
    }).join('');
  }

  els.githubSearchBody.addEventListener('change', e => {
    const cb = e.target.closest('.gh-cb');
    if (!cb || cb.disabled) return;
    if (cb.checked) {
      ui.addSelectedMap.set(cb.dataset.id, {
        id: cb.dataset.id,
        name: cb.dataset.name,
        category: 'GitHub',
        type: 'github'
      });
    } else {
      ui.addSelectedMap.delete(cb.dataset.id);
    }
    updateAddModalSelectionUi();
  });

  function syncCustomTypeUi() {
    const t = els.customTypeSelect.value;
    els.customInstallCmdWrap.hidden = (t !== 'script');
    els.customIdLabel.textContent = t === 'script' ? 'Unique ID' : `${t} Package Name`;
  }

  els.customTypeSelect.addEventListener('change', syncCustomTypeUi);
  syncCustomTypeUi();

  els.customCliForm.addEventListener('submit', async e => {
    e.preventDefault();
    const name = els.customNameInput.value.trim();
    const type = els.customTypeSelect.value;
    const id = els.customIdInput.value.trim();
    const category = els.customCategoryInput.value.trim() || 'CLI & Runtimes';
    const installCommand = els.customInstallCmdInput.value.trim();
    const checkCommand = els.customCheckCmdInput.value.trim();

    if (!name || !id) return;
    if (type === 'script' && !installCommand) {
      showToast('Install Command is required for PowerShell script entries.');
      return;
    }

    try {
      await api('/api/apps/add', {
        method: 'POST',
        body: JSON.stringify({
          apps: [{ id, name, category, type, installCommand, checkCommand }]
        })
      });
      els.customCliForm.reset();
      els.customCategoryInput.value = 'CLI & Runtimes';
      syncCustomTypeUi();
      closeModal('addModal');
      showToast(`Added "${name}" (${type}) to your list.`);
    } catch (err) {
      showError(err);
    }
  });

  // Add Apps Modal (Starter Packs + Search)
  function updateAddModalSelectionUi() {
    const n = ui.addSelectedMap.size;
    els.addModalSelectionInfo.textContent = `${n} selected`;
    els.confirmAddSelectedBtn.disabled = n === 0;
  }

  async function openAddModal() {
    ui.addSelectedMap.clear();
    updateAddModalSelectionUi();
    openModal('addModal');

    if (ui.catalogPacks.length === 0) {
      try {
        const data = await api('/api/catalog');
        ui.catalogPacks = asArray(data.packs);
      } catch (err) {
        showError(err);
      }
    }
    renderCatalogPacks();

    if (!ui.waitingForSearch && ui.wingetResults.length > 0) {
      renderWingetSearchResults(ui.wingetResults, ui.wingetSearchError, ui.wingetSearchQuery);
    }
    if (!ui.waitingForGitHubSearch && ui.gitHubResults.length > 0) {
      renderGitHubSearchResults(ui.gitHubResults, ui.gitHubSearchError, ui.gitHubSearchQuery);
    }
  }

  function renderCatalogPacks() {
    const existingIds = new Set(ui.apps.map(a => a.id.toLowerCase()));
    els.packsContainer.innerHTML = ui.catalogPacks.map(pack => {
      const rows = (pack.apps || []).map(app => {
        const already = existingIds.has(app.id.toLowerCase());
        const checked = ui.addSelectedMap.has(app.id) ? 'checked' : '';
        return `
          <div class="pack-app-row">
            <label>
              <input type="checkbox" class="pack-app-cb"
                     data-id="${escapeHtml(app.id)}"
                     data-name="${escapeHtml(app.name)}"
                     data-cat="${escapeHtml(app.category || 'General')}"
                     ${already ? 'disabled checked' : checked} />
              <span>${escapeHtml(app.name)}</span>
            </label>
            <span class="cat-tag">${already ? 'In list' : escapeHtml(app.category)}</span>
          </div>
        `;
      }).join('');

      return `
        <div class="pack-card">
          <div class="pack-head">
            <h3>${escapeHtml(pack.name)}</h3>
            <button type="button" class="btn btn-secondary btn-sm select-pack-btn" data-pack="${escapeHtml(pack.id)}">Select Pack</button>
          </div>
          <p class="pack-desc">${escapeHtml(pack.description)}</p>
          <div class="pack-apps">${rows}</div>
        </div>
      `;
    }).join('');
  }

  function findCatalogApp(id) {
    for (const pack of ui.catalogPacks) {
      const match = (pack.apps || []).find(a => a.id === id);
      if (match) return match;
    }
    return null;
  }

  els.packsContainer.addEventListener('change', e => {
    const cb = e.target.closest('.pack-app-cb');
    if (!cb || cb.disabled) return;
    if (cb.checked) {
      const full = findCatalogApp(cb.dataset.id);
      ui.addSelectedMap.set(cb.dataset.id, full ? { ...full } : { id: cb.dataset.id, name: cb.dataset.name, category: cb.dataset.cat });
    } else {
      ui.addSelectedMap.delete(cb.dataset.id);
    }
    updateAddModalSelectionUi();
  });

  els.packsContainer.addEventListener('click', e => {
    const btn = e.target.closest('.select-pack-btn');
    if (!btn) return;
    const pack = ui.catalogPacks.find(p => p.id === btn.dataset.pack);
    if (!pack) return;
    const existingIds = new Set(ui.apps.map(a => a.id.toLowerCase()));
    (pack.apps || []).forEach(app => {
      if (!existingIds.has(app.id.toLowerCase())) {
        ui.addSelectedMap.set(app.id, { ...app });
      }
    });
    renderCatalogPacks();
    updateAddModalSelectionUi();
  });

  els.wingetSearchForm.addEventListener('submit', async e => {
    e.preventDefault();
    const q = els.wingetSearchInput.value.trim();
    if (!q) return;
    const token = ++ui.wingetSearchToken;
    ui.waitingForSearch = true;
    els.wingetSearchBtn.disabled = true;
    els.wingetSearchStatus.textContent = `Searching winget for "${q}"...`;
    els.wingetSearchBody.innerHTML = '';
    try {
      await api('/api/search', { method: 'POST', body: JSON.stringify({ query: q, token }) });
    } catch (err) {
      if (ui.wingetSearchToken === token) {
        ui.waitingForSearch = false;
        els.wingetSearchBtn.disabled = false;
        els.wingetSearchStatus.textContent = `Search failed: ${(err && err.message) || err}`;
      }
    }
  });

  function renderWingetSearchResults(rows, err, query) {
    if (err) {
      els.wingetSearchStatus.textContent = `Search failed: ${err}`;
      return;
    }
    if (!rows || rows.length === 0) {
      els.wingetSearchStatus.textContent = `No packages found for "${query}".`;
      return;
    }
    els.wingetSearchStatus.textContent = `Found ${rows.length} package(s). Check any you want to add.`;
    const existingIds = new Set(ui.apps.map(a => a.id.toLowerCase()));

    els.wingetSearchBody.innerHTML = rows.map(r => {
      const id = String(r.Id || '');
      const name = String(r.Name || id);
      const already = existingIds.has(id.toLowerCase());
      const checked = ui.addSelectedMap.has(id) ? 'checked' : '';
      return `
        <tr>
          <td class="col-check">
            <input type="checkbox" class="search-cb"
                   data-id="${escapeHtml(id)}"
                   data-name="${escapeHtml(name)}"
                   ${already ? 'disabled checked' : checked} />
          </td>
          <td>${escapeHtml(name)}</td>
          <td class="app-id">${escapeHtml(id)}</td>
          <td>${escapeHtml(r.Version || '')}</td>
          <td>${escapeHtml(r.Source || '')}</td>
        </tr>
      `;
    }).join('');
  }

  els.wingetSearchBody.addEventListener('change', e => {
    const cb = e.target.closest('.search-cb');
    if (!cb || cb.disabled) return;
    if (cb.checked) {
      ui.addSelectedMap.set(cb.dataset.id, { id: cb.dataset.id, name: cb.dataset.name, category: 'General' });
    } else {
      ui.addSelectedMap.delete(cb.dataset.id);
    }
    updateAddModalSelectionUi();
  });

  els.confirmAddSelectedBtn.addEventListener('click', async () => {
    const apps = Array.from(ui.addSelectedMap.values());
    if (apps.length === 0) return;
    els.confirmAddSelectedBtn.disabled = true;
    try {
      const res = await api('/api/apps/add', { method: 'POST', body: JSON.stringify({ apps }) });
      closeModal('addModal');
      showToast(`Added ${res.added} app(s) to your list.`);
    } catch (err) {
      showError(err);
    } finally {
      els.confirmAddSelectedBtn.disabled = false;
    }
  });

  els.openAddModalBtn.addEventListener('click', openAddModal);
  els.emptyAddBtn.addEventListener('click', openAddModal);

  // Snapshot PC Modal
  function updateSnapshotSelectionUi() {
    const n = ui.snapshotSelectedMap.size;
    els.snapshotSelectionInfo.textContent = `${n} selected`;
    els.confirmSnapshotAddBtn.disabled = n === 0;
  }

  async function triggerSnapshotScan() {
    ui.waitingForSnapshot = true;
    els.snapshotRescanBtn.disabled = true;
    els.snapshotStatus.textContent = 'Scanning installed winget packages on this PC...';
    els.snapshotBody.innerHTML = '';
    try {
      await api('/api/snapshot', { method: 'POST' });
    } catch (err) {
      ui.waitingForSnapshot = false;
      els.snapshotRescanBtn.disabled = false;
      els.snapshotStatus.textContent = `Snapshot failed: ${(err && err.message) || err}`;
      showError(err);
    }
  }

  function renderSnapshotResults(err) {
    if (err) {
      els.snapshotStatus.textContent = `Snapshot failed: ${err}`;
      return;
    }
    const q = els.snapshotFilterInput.value.trim().toLowerCase();
    const filtered = ui.snapshotApps.filter(r =>
      !q || String(r.Name || '').toLowerCase().includes(q) || String(r.Id || '').toLowerCase().includes(q)
    );
    els.snapshotStatus.textContent = `Found ${ui.snapshotApps.length} winget package(s) on this PC.`;
    const existingIds = new Set(ui.apps.map(a => a.id.toLowerCase()));

    els.snapshotBody.innerHTML = filtered.map(r => {
      const id = String(r.Id || '');
      const name = String(r.Name || id);
      const already = existingIds.has(id.toLowerCase());
      const checked = ui.snapshotSelectedMap.has(id) ? 'checked' : '';
      return `
        <tr>
          <td class="col-check">
            <input type="checkbox" class="snap-cb"
                   data-id="${escapeHtml(id)}"
                   data-name="${escapeHtml(name)}"
                   ${already ? 'disabled checked' : checked} />
          </td>
          <td>${escapeHtml(name)}</td>
          <td class="app-id">${escapeHtml(id)}</td>
          <td>${escapeHtml(r.Version || '')}</td>
        </tr>
      `;
    }).join('');
  }

  els.openSnapshotModalBtn.addEventListener('click', () => {
    ui.snapshotSelectedMap.clear();
    updateSnapshotSelectionUi();
    openModal('snapshotModal');
    if (ui.snapshotApps.length === 0 && !ui.waitingForSnapshot) triggerSnapshotScan();
    else if (!ui.waitingForSnapshot) renderSnapshotResults(ui.snapshotError);
  });

  els.snapshotRescanBtn.addEventListener('click', triggerSnapshotScan);
  els.snapshotFilterInput.addEventListener('input', () => renderSnapshotResults(ui.snapshotError));

  els.snapshotBody.addEventListener('change', e => {
    const cb = e.target.closest('.snap-cb');
    if (!cb || cb.disabled) return;
    if (cb.checked) {
      ui.snapshotSelectedMap.set(cb.dataset.id, { id: cb.dataset.id, name: cb.dataset.name, category: 'General' });
    } else {
      ui.snapshotSelectedMap.delete(cb.dataset.id);
    }
    updateSnapshotSelectionUi();
  });

  els.confirmSnapshotAddBtn.addEventListener('click', async () => {
    const apps = Array.from(ui.snapshotSelectedMap.values());
    if (apps.length === 0) return;
    els.confirmSnapshotAddBtn.disabled = true;
    try {
      const res = await api('/api/apps/add', { method: 'POST', body: JSON.stringify({ apps }) });
      closeModal('snapshotModal');
      showToast(`Saved ${res.added} app(s) from this PC.`);
    } catch (err) {
      showError(err);
    } finally {
      els.confirmSnapshotAddBtn.disabled = false;
    }
  });

  // Heartbeat keeps the server alive while this page is open. Shutdown is explicit
  // so reloading or closing one of several tabs does not stop the local server.
  setInterval(() => {
    api('/api/ping', { method: 'POST' }).catch(() => {});
  }, 3000);

  if (els.quitBtn) {
    els.quitBtn.addEventListener('click', async () => {
      if (!confirm('Quit Resurrect? Close this window first if other tabs are still using it.')) return;
      try {
        await api('/api/shutdown', { method: 'POST' });
        showToast('Resurrect has stopped. You can close this window.');
      } catch (err) {
        showError(err);
      }
    });
  }

  pollState();
})();
