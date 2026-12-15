// Reports what the popup can see, through its title, for native/scripts/extension-popup.mjs.
(async () => {
  try {
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
    await chrome.storage.local.set({ seen: tab && tab.url });
    const stored = await chrome.storage.local.get('seen');
    document.title = 'OK ' + JSON.stringify({ url: tab && tab.url, title: tab && tab.title, stored: stored.seen, runtime: !!chrome.runtime.id });
  } catch (error) { document.title = 'ERR ' + error; }
})();
