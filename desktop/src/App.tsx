import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  Clock,
  ExternalLink,
  Folder,
  FolderOpen,
  History,
  Inbox,
  Leaf,
  RefreshCw,
  Search,
  Settings,
  Shield,
  Sparkles,
  Undo2
} from 'lucide-react';
import type {
  CleanUpItem,
  DeweySettings,
  FileProposal,
  PreviewData,
  UndoRecord
} from '../electron/core/types';

type Section = 'inbox' | 'folders' | 'history' | 'cleanup' | 'vault' | 'search' | 'settings';

const DEFAULT_SETTINGS: DeweySettings = {
  useTitleCase: true,
  dateAtStart: false,
  includeAmountInNames: true,
  autoSortMode: 'reviewFirst',
  quietHoursEnabled: false,
  quietHoursStart: '22:00',
  quietHoursEnd: '07:00',
  notificationsEnabled: true,
  sensitiveHandling: 'moveToPrivateVault',
  managedFolders: []
};

function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

export function App() {
  const [section, setSection] = useState<Section>('inbox');
  const [viewMode, setViewMode] = useState<'canvas' | 'list'>('canvas');
  const [activeFolder, setActiveFolder] = useState<string | null>(null);
  const [proposals, setProposals] = useState<FileProposal[]>([]);
  const [history, setHistory] = useState<UndoRecord[]>([]);
  const [cleanUpItems, setCleanUpItems] = useState<CleanUpItem[]>([]);
  const [settings, setSettings] = useState<DeweySettings>(DEFAULT_SETTINGS);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [selectedBucket, setSelectedBucket] = useState<string | null>(null);
  const [preview, setPreview] = useState<PreviewData | null>(null);
  const [dryRun, setDryRun] = useState(false);
  const [searchQuery, setSearchQuery] = useState('');
  const [statusMessage, setStatusMessage] = useState<string | null>(null);

  const refreshAll = useCallback(
    async (folder: string | null, currentSettings: DeweySettings) => {
      const hist = await window.dewey.getHistory();
      setHistory(hist);
      if (!folder) {
        setProposals([]);
        setCleanUpItems([]);
        return;
      }
      const [scanned, cleanup] = await Promise.all([
        window.dewey.scanFolder(folder, currentSettings),
        window.dewey.scanCleanUp(folder)
      ]);
      setProposals(scanned);
      setCleanUpItems(cleanup);
    },
    []
  );

  useEffect(() => {
    window.dewey.loadSettings().then((loaded) => {
      setSettings(loaded);
      const first = loaded.managedFolders[0] ?? null;
      setActiveFolder(first);
      refreshAll(first, loaded);
    });
  }, [refreshAll]);

  useEffect(() => {
    const autoSortOn = settings.autoSortMode !== 'paused';
    window.dewey.watchFolder(autoSortOn ? activeFolder : null);
    const unsub = window.dewey.onFolderChanged(() => {
      if (activeFolder) refreshAll(activeFolder, settings);
    });
    return () => unsub();
  }, [activeFolder, settings, refreshAll]);

  const selectedProposal = useMemo(
    () => proposals.find((p) => p.id === selectedId) ?? null,
    [proposals, selectedId]
  );

  useEffect(() => {
    if (!selectedProposal) {
      setPreview(null);
      return;
    }
    window.dewey.getPreview(selectedProposal.sourcePath).then(setPreview);
  }, [selectedProposal]);

  const updateSettings = async (patch: Partial<DeweySettings>) => {
    const next = { ...settings, ...patch };
    setSettings(next);
    await window.dewey.saveSettings(next);
    if (activeFolder) await refreshAll(activeFolder, next);
  };

  const handlePickFolder = async () => {
    const picked = await window.dewey.pickFolder();
    if (!picked) return;
    const folders = settings.managedFolders.includes(picked)
      ? settings.managedFolders
      : [picked, ...settings.managedFolders];
    setActiveFolder(picked);
    await updateSettings({ managedFolders: folders });
    setSection('inbox');
  };

  const handleSort = async () => {
    if (!activeFolder || proposals.length === 0) return;
    const targetList = proposals.filter((p) => !p.isSensitive || settings.sensitiveHandling === 'moveToPrivateVault');
    const results = await window.dewey.applyProposals(activeFolder, targetList, dryRun);
    if (dryRun) {
      setStatusMessage(`Dry Run: ${results.length} file(s) would be organized (nothing moved).`);
    } else {
      setStatusMessage(`Sorted ${results.filter((r) => r.applied).length} file(s) safely.`);
      await refreshAll(activeFolder, settings);
    }
  };

  const handleUndo = async () => {
    const count = await window.dewey.undoLastBatch();
    setStatusMessage(count > 0 ? `Undid ${count} file operation(s).` : 'Nothing to undo.');
    await refreshAll(activeFolder, settings);
  };

  const vaultItems = useMemo(() => proposals.filter((p) => p.isSensitive), [proposals]);
  const filteredProposals = useMemo(() => {
    let list = proposals;
    if (selectedBucket) {
      list = list.filter((p) => p.destinationFolder === selectedBucket);
    }
    if (section === 'search' && searchQuery.trim()) {
      const q = searchQuery.toLowerCase();
      list = list.filter(
        (p) =>
          p.originalName.toLowerCase().includes(q) ||
          p.suggestedName.toLowerCase().includes(q) ||
          p.destinationFolder.toLowerCase().includes(q)
      );
    }
    return list;
  }, [proposals, selectedBucket, section, searchQuery]);

  const buckets = useMemo(() => {
    const map = new Map<string, FileProposal[]>();
    for (const p of proposals) {
      const arr = map.get(p.destinationFolder) ?? [];
      arr.push(p);
      map.set(p.destinationFolder, arr);
    }
    return Array.from(map.entries());
  }, [proposals]);

  const mediaBuckets = buckets.filter(([k]) => ['Screenshots', 'Recordings'].includes(k));
  const docBuckets = buckets.filter(([k]) => !['Screenshots', 'Recordings'].includes(k));

  return (
    <div className="app-shell">
      <aside className="sidebar">
        <div className="search-box">
          <Search size={14} color="#9aa69f" />
          <input
            placeholder="Find a file by what it is"
            value={searchQuery}
            onChange={(e) => {
              setSearchQuery(e.target.value);
              if (e.target.value.trim()) setSection('search');
            }}
          />
        </div>

        <div className="nav-label">Workspace</div>
        <button className={`nav-item ${section === 'inbox' ? 'active' : ''}`} onClick={() => setSection('inbox')}>
          <span className="nav-item-left"><Inbox size={15} /> Inbox</span>
          <span className="badge">{proposals.length}</span>
        </button>
        <button className={`nav-item ${section === 'folders' ? 'active' : ''}`} onClick={() => setSection('folders')}>
          <span className="nav-item-left"><Folder size={15} /> Folders</span>
          <span className="badge">{settings.managedFolders.length}</span>
        </button>

        <div className="nav-label">Activity</div>
        <button className={`nav-item ${section === 'history' ? 'active' : ''}`} onClick={() => setSection('history')}>
          <span className="nav-item-left"><History size={15} /> History</span>
          <span className="badge">{history.length}</span>
        </button>
        <button className={`nav-item ${section === 'cleanup' ? 'active' : ''}`} onClick={() => setSection('cleanup')}>
          <span className="nav-item-left"><Sparkles size={15} /> Clean Up</span>
          <span className={`badge ${cleanUpItems.length > 0 ? 'warn' : ''}`}>{cleanUpItems.length}</span>
        </button>
        <button className={`nav-item ${section === 'vault' ? 'active' : ''}`} onClick={() => setSection('vault')}>
          <span className="nav-item-left"><Shield size={15} /> Private Vault</span>
          <span className={`badge ${vaultItems.length > 0 ? 'warn' : ''}`}>{vaultItems.length}</span>
        </button>
        <button className={`nav-item ${section === 'search' ? 'active' : ''}`} onClick={() => setSection('search')}>
          <span className="nav-item-left"><Search size={15} /> Search</span>
        </button>

        <div className="nav-label">System</div>
        <button className={`nav-item ${section === 'settings' ? 'active' : ''}`} onClick={() => setSection('settings')}>
          <span className="nav-item-left"><Settings size={15} /> Settings</span>
        </button>

        <div className="sidebar-footer">
          <button className="btn" onClick={handlePickFolder} style={{ width: '100%', justifyContent: 'center' }}>
            + Add Folder…
          </button>

          <div className="autosort-card">
            <div>
              <div style={{ fontSize: 12, fontWeight: 600 }}>Auto-sort</div>
              <div style={{ fontSize: 11, color: 'var(--text-secondary)' }}>
                {settings.autoSortMode === 'paused' ? 'Paused' : 'Active'}
              </div>
            </div>
            <input
              type="checkbox"
              checked={settings.autoSortMode !== 'paused'}
              onChange={(e) =>
                updateSettings({ autoSortMode: e.target.checked ? 'reviewFirst' : 'paused' })
              }
            />
          </div>

          <div style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 11, color: 'var(--text-secondary)' }}>
            <Leaf size={13} color="#78a38f" /> 100% On-Device Naming
          </div>
        </div>
      </aside>

      <main className="main-area">
        <header className="header-bar">
          <div>
            <div style={{ fontSize: 11, letterSpacing: '0.1em', color: '#78a38f', fontWeight: 600 }}>
              DEWEY
            </div>
            <h1 className="serif-title">
              {activeFolder ? `Your ${activeFolder.split(/[/\\]/).pop()} folder, ready to sort` : 'Choose a folder to organize'}
            </h1>
            <div style={{ fontSize: 12, color: 'var(--text-secondary)' }}>
              {proposals.length} files · {vaultItems.length} sensitive
            </div>
            {statusMessage && <div className="status-banner">{statusMessage}</div>}
          </div>

          <div className="toolbar-actions">
            <button className="btn" onClick={handlePickFolder}>
              <FolderOpen size={14} /> Folder…
            </button>
            <button className="btn" onClick={() => activeFolder && refreshAll(activeFolder, settings)} disabled={!activeFolder}>
              <RefreshCw size={14} /> Rescan
            </button>
            <label className="btn" style={{ cursor: 'pointer' }}>
              <input type="checkbox" checked={dryRun} onChange={(e) => setDryRun(e.target.checked)} />
              Dry Run
            </label>
            <button className="btn" onClick={handleUndo} disabled={history.filter((h) => h.status === 'completed').length === 0}>
              <Undo2 size={14} /> Undo
            </button>
            <button className="btn btn-primary" onClick={handleSort} disabled={proposals.length === 0}>
              <Leaf size={14} /> Sort {proposals.length} Files
            </button>
          </div>
        </header>

        <div className="workspace-split">
          <div className="canvas-scroll">
            {(section === 'inbox' || section === 'search') && (
              <>
                <div style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
                  <span style={{ fontSize: 12, color: 'var(--text-secondary)' }}>View</span>
                  <button className={`btn ${viewMode === 'canvas' ? 'btn-primary' : ''}`} onClick={() => setViewMode('canvas')}>
                    Canvas
                  </button>
                  <button className={`btn ${viewMode === 'list' ? 'btn-primary' : ''}`} onClick={() => setViewMode('list')}>
                    Review List
                  </button>
                  {selectedBucket && (
                    <button className="btn" onClick={() => setSelectedBucket(null)}>
                      Clear filter ({selectedBucket})
                    </button>
                  )}
                </div>

                {viewMode === 'canvas' && section === 'inbox' ? (
                  <div className="spatial-grid">
                    <div>
                      <div style={{ fontSize: 12, color: '#d97757', marginBottom: 8, fontWeight: 600 }}>
                        Photos & Media
                      </div>
                      {mediaBuckets.length === 0 && (
                        <div className="bucket-card" style={{ color: 'var(--text-secondary)', fontSize: 12 }}>
                          Media & screenshots appear here
                        </div>
                      )}
                      {mediaBuckets.map(([name, items]) => (
                        <div
                          key={name}
                          className={`bucket-card ${selectedBucket === name ? 'selected' : ''}`}
                          onClick={() => {
                            setSelectedBucket(name);
                            setSelectedId(items[0]?.id ?? null);
                          }}
                        >
                          <div style={{ display: 'flex', justifyContent: 'space-between', fontWeight: 600 }}>
                            <span>📁 {name}</span>
                            <span>{items.length}</span>
                          </div>
                        </div>
                      ))}
                    </div>

                    <div className="orb-stage">
                      <div className="orb">
                        {proposals.slice(0, 5).map((p, idx) => {
                          const angle = (idx / Math.max(1, Math.min(5, proposals.length))) * Math.PI * 2;
                          const x = Math.cos(angle) * 52;
                          const y = Math.sin(angle) * 52;
                          return (
                            <div
                              key={p.id}
                              className="floating-chip"
                              style={{
                                transform: `translate(${x}px, ${y}px)`,
                                animationDelay: `${idx * 0.4}s`
                              }}
                              onClick={() => setSelectedId(p.id)}
                              title={p.originalName}
                            >
                              <span>📄</span>
                              <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', width: '100%', whiteSpace: 'nowrap' }}>
                                {p.ext || 'file'}
                              </span>
                            </div>
                          );
                        })}
                      </div>
                      <div style={{ marginTop: 12, fontSize: 13, fontWeight: 600 }}>
                        {proposals.length} waiting to file
                      </div>
                    </div>

                    <div>
                      <div style={{ fontSize: 12, color: '#78a38f', marginBottom: 8, fontWeight: 600 }}>
                        Documents & Finance
                      </div>
                      {docBuckets.length === 0 && (
                        <div className="bucket-card" style={{ color: 'var(--text-secondary)', fontSize: 12 }}>
                          Invoices, PDFs & docs appear here
                        </div>
                      )}
                      {docBuckets.map(([name, items]) => (
                        <div
                          key={name}
                          className={`bucket-card ${selectedBucket === name ? 'selected' : ''}`}
                          onClick={() => {
                            setSelectedBucket(name);
                            setSelectedId(items[0]?.id ?? null);
                          }}
                        >
                          <div style={{ display: 'flex', justifyContent: 'space-between', fontWeight: 600 }}>
                            <span>📁 {name}</span>
                            <span>{items.length}</span>
                          </div>
                        </div>
                      ))}
                    </div>
                  </div>
                ) : (
                  <table className="review-table">
                    <thead>
                      <tr>
                        <th>Original</th>
                        <th>Suggested Name</th>
                        <th>Destination</th>
                        <th>Confidence</th>
                      </tr>
                    </thead>
                    <tbody>
                      {filteredProposals.map((p) => (
                        <tr key={p.id} onClick={() => setSelectedId(p.id)} style={{ cursor: 'pointer' }}>
                          <td>{p.originalName}</td>
                          <td>
                            <input
                              className="inline-input"
                              value={p.suggestedName}
                              onChange={(e) =>
                                setProposals((prev) =>
                                  prev.map((item) =>
                                    item.id === p.id ? { ...item, suggestedName: e.target.value } : item
                                  )
                                )
                              }
                            />
                          </td>
                          <td>
                            <input
                              className="inline-input"
                              value={p.destinationFolder}
                              onChange={(e) =>
                                setProposals((prev) =>
                                  prev.map((item) =>
                                    item.id === p.id ? { ...item, destinationFolder: e.target.value } : item
                                  )
                                )
                              }
                            />
                          </td>
                          <td>{p.confidence}%</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                )}
              </>
            )}

            {section === 'folders' && (
              <div>
                <h3>Managed Folders</h3>
                {settings.managedFolders.map((f) => (
                  <div key={f} className="bucket-card" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                    <span onClick={() => { setActiveFolder(f); refreshAll(f, settings); setSection('inbox'); }}>
                      📁 {f}
                    </span>
                    <button
                      className="btn"
                      onClick={() => updateSettings({ managedFolders: settings.managedFolders.filter((x) => x !== f) })}
                    >
                      Remove
                    </button>
                  </div>
                ))}
              </div>
            )}

            {section === 'history' && (
              <div>
                <h3>Operation History</h3>
                {history.map((rec) => (
                  <div key={rec.id} className="bucket-card" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                    <div>
                      <div style={{ fontSize: 12.5, fontWeight: 600 }}>
                        {rec.sourcePath.split(/[/\\]/).pop()} → {rec.destinationPath.split(/[/\\]/).pop()}
                      </div>
                      <div style={{ fontSize: 11, color: 'var(--text-secondary)' }}>
                        {rec.status.toUpperCase()} · {new Date(rec.timestamp).toLocaleString()}
                      </div>
                    </div>
                    {rec.status === 'completed' && (
                      <button
                        className="btn"
                        onClick={async () => {
                          await window.dewey.undoSingle(rec.id);
                          refreshAll(activeFolder, settings);
                        }}
                      >
                        Undo
                      </button>
                    )}
                  </div>
                ))}
              </div>
            )}

            {section === 'cleanup' && (
              <div>
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                  <h3>Clean Up Candidates (Moves to Clean Up folder — never deletes)</h3>
                  <button
                    className="btn btn-primary"
                    disabled={cleanUpItems.length === 0 || !activeFolder}
                    onClick={async () => {
                      if (!activeFolder) return;
                      const moved = await window.dewey.moveCleanUpItems(activeFolder, cleanUpItems);
                      setStatusMessage(`Moved ${moved} item(s) to Clean Up folder.`);
                      refreshAll(activeFolder, settings);
                    }}
                  >
                    Move All to Clean Up
                  </button>
                </div>
                {cleanUpItems.map((item) => (
                  <div key={item.id} className="bucket-card">
                    <div style={{ fontWeight: 600 }}>{item.name}</div>
                    <div style={{ fontSize: 11.5, color: 'var(--text-secondary)' }}>
                      {item.reason} · {formatBytes(item.sizeBytes)}
                    </div>
                  </div>
                ))}
              </div>
            )}

            {section === 'vault' && (
              <div>
                <h3>Private Vault ({vaultItems.length})</h3>
                <p style={{ fontSize: 12, color: 'var(--text-secondary)' }}>
                  Sensitive documents are flagged locally without storing sensitive numbers in logs or indexes.
                </p>
                {vaultItems.map((item) => (
                  <div key={item.id} className="bucket-card" onClick={() => setSelectedId(item.id)}>
                    <div style={{ fontWeight: 600 }}>{item.originalName}</div>
                    <div style={{ fontSize: 11.5, color: '#d97757' }}>{item.sensitivityReason}</div>
                  </div>
                ))}
              </div>
            )}

            {section === 'settings' && (
              <div style={{ display: 'flex', flexDirection: 'column', gap: 14, maxWidth: 620 }}>
                <h3>Preferences & Developer</h3>
                <div className="bucket-card">
                  <div style={{ fontWeight: 600, marginBottom: 8 }}>Naming Format</div>
                  <label style={{ display: 'block', marginBottom: 6 }}>
                    <input type="checkbox" checked={settings.useTitleCase} onChange={(e) => updateSettings({ useTitleCase: e.target.checked })} /> Use Title Case
                  </label>
                  <label style={{ display: 'block', marginBottom: 6 }}>
                    <input type="checkbox" checked={settings.dateAtStart} onChange={(e) => updateSettings({ dateAtStart: e.target.checked })} /> Place Date at Start of Name
                  </label>
                  <label style={{ display: 'block' }}>
                    <input type="checkbox" checked={settings.includeAmountInNames} onChange={(e) => updateSettings({ includeAmountInNames: e.target.checked })} /> Include Amount in Name
                  </label>
                </div>

                <div className="bucket-card">
                  <div style={{ fontWeight: 600, marginBottom: 8 }}>
                    <Clock size={14} style={{ verticalAlign: 'middle' }} /> Auto-Sort & Quiet Hours
                  </div>
                  <label style={{ display: 'block', marginBottom: 6 }}>
                    <input type="checkbox" checked={settings.quietHoursEnabled} onChange={(e) => updateSettings({ quietHoursEnabled: e.target.checked })} /> Enable Quiet Hours
                  </label>
                </div>

                <div className="bucket-card">
                  <div style={{ fontWeight: 600, marginBottom: 6 }}>About</div>
                  <div style={{ fontSize: 12.5 }}>Developer: Sunny Sahsi</div>
                  <div style={{ fontSize: 12.5, marginTop: 4 }}>
                    Portfolio:{' '}
                    <button
                      className="btn"
                      style={{ padding: '3px 8px' }}
                      onClick={() => window.dewey.openExternal('https://sunnysahsi.com')}
                    >
                      sunnysahsi.com <ExternalLink size={12} />
                    </button>
                  </div>
                </div>
              </div>
            )}
          </div>

          <aside className="inspector">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <span style={{ fontWeight: 600 }}>Preview</span>
              {selectedProposal && (
                <div style={{ display: 'flex', gap: 6 }}>
                  <button className="btn" style={{ padding: '4px 8px' }} onClick={() => window.dewey.openFile(selectedProposal.sourcePath)}>
                    Open
                  </button>
                  <button className="btn" style={{ padding: '4px 8px' }} onClick={() => window.dewey.revealFile(selectedProposal.sourcePath)}>
                    Reveal
                  </button>
                </div>
              )}
            </div>

            {selectedProposal ? (
              <>
                <div className="preview-box">
                  {preview?.kind === 'image' && preview.dataUrl && (
                    <img src={preview.dataUrl} alt={selectedProposal.originalName} style={{ maxWidth: '100%', maxHeight: 210, borderRadius: 8 }} />
                  )}
                  {preview?.kind === 'text' && (
                    <pre style={{ fontSize: 11, whiteSpace: 'pre-wrap', margin: 0, maxHeight: 210, overflow: 'auto' }}>
                      {preview.textSnippet}
                    </pre>
                  )}
                  {(preview?.kind === 'pdf' || preview?.kind === 'binary' || !preview) && (
                    <div style={{ textAlign: 'center', color: 'var(--text-secondary)' }}>
                      <div style={{ fontSize: 28 }}>📄</div>
                      <div style={{ fontSize: 12, marginTop: 6 }}>{selectedProposal.ext.toUpperCase() || 'FILE'}</div>
                      <div style={{ fontSize: 11 }}>{formatBytes(selectedProposal.sizeBytes)}</div>
                    </div>
                  )}
                </div>

                <div className="bucket-card">
                  <div style={{ fontSize: 12, fontWeight: 600, color: '#d97757' }}>Why this name?</div>
                  <div style={{ fontSize: 12, marginTop: 4 }}>{selectedProposal.rationale}</div>
                  <div style={{ fontSize: 11, color: 'var(--text-secondary)', marginTop: 6 }}>
                    {selectedProposal.originalName} → {selectedProposal.suggestedName}
                  </div>
                </div>

                <div className="bucket-card">
                  <div style={{ fontSize: 12, fontWeight: 600, marginBottom: 6 }}>Extracted Fields</div>
                  <div style={{ fontSize: 12, display: 'flex', justifyContent: 'space-between' }}>
                    <span style={{ color: 'var(--text-secondary)' }}>Kind</span>
                    <span>{selectedProposal.kind}</span>
                  </div>
                  <div style={{ fontSize: 12, display: 'flex', justifyContent: 'space-between', marginTop: 4 }}>
                    <span style={{ color: 'var(--text-secondary)' }}>Confidence</span>
                    <span>{selectedProposal.confidence}%</span>
                  </div>
                  <div style={{ fontSize: 12, display: 'flex', justifyContent: 'space-between', marginTop: 4 }}>
                    <span style={{ color: 'var(--text-secondary)' }}>Engine</span>
                    <span>{selectedProposal.engine}</span>
                  </div>
                </div>
              </>
            ) : (
              <div style={{ textAlign: 'center', color: 'var(--text-secondary)', marginTop: 60, fontSize: 12.5 }}>
                Select a file to inspect its preview, extracted fields, and naming rationale.
              </div>
            )}
          </aside>
        </div>
      </main>
    </div>
  );
}

