chrome.action.onClicked.addListener(tab => {
  const opening = chrome.sidePanel.open({ windowId: tab.windowId });
  if (tab.id) chrome.storage.session.set({ selectedTab: tab.id });
  opening.catch(error => console.error('Could not open Boomerang:', error.message));
});
