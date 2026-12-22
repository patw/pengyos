(function () {
  const hasBrowser = typeof browser !== "undefined";
  const api = hasBrowser ? browser : chrome;
  const BRIDGE_URL = "http://127.0.0.1:17842";

  const contentEl = document.getElementById("content");
  const originEl = document.getElementById("origin");
  const statusEl = document.getElementById("status");
  const unpairBtn = document.getElementById("unpair");

  let activeTab = null;
  let activeOrigin = "";

  function setStatus(msg) {
    statusEl.textContent = msg || "";
  }

  function storageGet(key) {
    if (hasBrowser) {
      return api.storage.local
        .get(key)
        .then((items) => (items ? items[key] : undefined))
        .catch(() => undefined);
    }
    return new Promise((resolve) => {
      try {
        api.storage.local.get(key, (items) => resolve(items ? items[key] : undefined));
      } catch (_) {
        resolve(undefined);
      }
    });
  }

  function storageSet(obj) {
    if (hasBrowser) {
      return api.storage.local.set(obj).catch(() => {});
    }
    return new Promise((resolve) => {
      try {
        api.storage.local.set(obj, () => resolve());
      } catch (_) {
        resolve();
      }
    });
  }

  function getActiveTab() {
    if (hasBrowser) {
      return api.tabs
        .query({ active: true, currentWindow: true })
        .then((tabs) => (tabs && tabs[0] ? tabs[0] : null))
        .catch(() => null);
    }
    return new Promise((resolve) => {
      try {
        api.tabs.query({ active: true, currentWindow: true }, (tabs) =>
          resolve(tabs && tabs[0] ? tabs[0] : null)
        );
      } catch (_) {
        resolve(null);
      }
    });
  }

  function sendTabMessageRaw(tabId, payload) {
    if (hasBrowser) {
      return api.tabs.sendMessage(tabId, payload);
    }
    return new Promise((resolve, reject) => {
      try {
        api.tabs.sendMessage(tabId, payload, (ans) => {
          if (chrome.runtime && chrome.runtime.lastError) {
            reject(new Error(chrome.runtime.lastError.message));
          } else {
            resolve(ans);
          }
        });
      } catch (err) {
        reject(err);
      }
    });
  }

  function injectContentScript(tabId) {
    if (hasBrowser) {
      if (api.tabs && typeof api.tabs.executeScript === "function") {
        return api.tabs.executeScript(tabId, { file: "content.js" });
      }
      if (api.scripting && typeof api.scripting.executeScript === "function") {
        return api.scripting.executeScript({ target: { tabId }, files: ["content.js"] });
      }
      return Promise.reject(new Error("executeScript unavailable"));
    }
    return new Promise((resolve, reject) => {
      try {
        api.tabs.executeScript(tabId, { file: "content.js" }, () => {
          if (chrome.runtime && chrome.runtime.lastError) {
            reject(new Error(chrome.runtime.lastError.message));
          } else {
            resolve();
          }
        });
      } catch (err) {
        reject(err);
      }
    });
  }

  async function sendTabMessage(tabId, payload) {
    try {
      const ans = await sendTabMessageRaw(tabId, payload);
      return ans || { ok: false, error: "empty response from page" };
    } catch (firstErr) {
      // Tab may have been opened before the extension was installed; inject and retry once.
      try {
        await injectContentScript(tabId);
        const ans = await sendTabMessageRaw(tabId, payload);
        return ans || { ok: false, error: "empty response after inject" };
      } catch (secondErr) {
        return {
          ok: false,
          error: (secondErr && secondErr.message) || (firstErr && firstErr.message) || "tab message failed",
        };
      }
    }
  }

  function renderPairing(reason) {
    unpairBtn.style.display = "none";
    contentEl.innerHTML = "";
    const card = document.createElement("div");
    card.className = "card";

    const p = document.createElement("div");
    p.className = "muted";
    p.textContent =
      reason ||
      "Pair with Pengy Secrets: press Super+P → Settings → Copy Waddle Pairing Token, then paste below.";

    const input = document.createElement("input");
    input.type = "password";
    input.placeholder = "Paste 64-char pairing token…";

    const btn = document.createElement("button");
    btn.className = "primary";
    btn.textContent = "Connect";
    btn.style.width = "100%";
    btn.addEventListener("click", async () => {
      const tok = input.value.trim();
      if (!tok) {
        setStatus("Paste the pairing token first.");
        return;
      }
      await storageSet({ bridgeToken: tok });
      setStatus("Connecting…");
      await loadMatches();
    });

    card.appendChild(p);
    card.appendChild(input);
    card.appendChild(btn);
    contentEl.appendChild(card);
  }

  function renderMessage(msg, showRetry) {
    contentEl.innerHTML = "";
    const card = document.createElement("div");
    card.className = "card";
    const p = document.createElement("div");
    p.className = "muted";
    p.textContent = msg;
    card.appendChild(p);
    if (showRetry) {
      const btn = document.createElement("button");
      btn.textContent = "Retry";
      btn.style.marginTop = "8px";
      btn.addEventListener("click", () => loadMatches());
      card.appendChild(btn);
    }
    contentEl.appendChild(card);
  }

  function renderEntries(entries) {
    contentEl.innerHTML = "";
    if (!entries.length) {
      renderMessage(`No saved logins match ${activeOrigin}.`, false);
      return;
    }
    for (const e of entries) {
      const card = document.createElement("div");
      card.className = "card entry";

      const meta = document.createElement("div");
      meta.className = "entry-meta";
      const title = document.createElement("div");
      title.className = "entry-title";
      title.textContent = e.title || "(untitled)";
      const user = document.createElement("div");
      user.className = "entry-user";
      user.textContent = e.username || e.url || "";
      meta.appendChild(title);
      meta.appendChild(user);

      const actions = document.createElement("div");
      actions.className = "actions";

      if (e.totp) {
        const totpBtn = document.createElement("button");
        totpBtn.textContent = `2FA ${e.totp}`;
        totpBtn.title = `Copy 2FA code (${e.totp_remaining || 30}s left)`;
        totpBtn.addEventListener("click", async () => {
          try {
            await navigator.clipboard.writeText(e.totp);
            setStatus(`Copied 2FA code for ${e.title}`);
          } catch (_) {
            setStatus(`2FA: ${e.totp}`);
          }
        });
        actions.appendChild(totpBtn);
      }

      const fillBtn = document.createElement("button");
      fillBtn.className = "primary";
      fillBtn.textContent = "Fill";
      fillBtn.addEventListener("click", async () => {
        if (!activeTab) return;
        const ans = await sendTabMessage(activeTab.id, {
          type: "PENGY_FILL",
          username: e.username,
          password: e.password,
        });
        if (ans && ans.ok) {
          setStatus(`Filled ${e.title}`);
        } else if (ans && ans.error) {
          setStatus(`Fill failed: ${ans.error}`);
        } else {
          setStatus("No visible login form found on this page.");
        }
      });
      actions.appendChild(fillBtn);

      card.appendChild(meta);
      card.appendChild(actions);
      contentEl.appendChild(card);
    }
  }

  async function loadMatches() {
    setStatus("");
    activeTab = await getActiveTab();
    if (!activeTab || !activeTab.url) {
      renderMessage("No active web page.", false);
      return;
    }
    let parsed;
    try {
      parsed = new URL(activeTab.url);
    } catch (_) {
      renderMessage("Autofill is only available on http(s) pages.", false);
      return;
    }
    if (parsed.protocol !== "http:" && parsed.protocol !== "https:") {
      originEl.textContent = parsed.protocol;
      renderMessage("Autofill is only available on http(s) pages.", false);
      return;
    }
    activeOrigin = parsed.origin;
    originEl.textContent = parsed.host;

    const token = await storageGet("bridgeToken");
    if (!token) {
      renderPairing();
      return;
    }
    unpairBtn.style.display = "inline";

    try {
      const resp = await fetch(`${BRIDGE_URL}/lookup`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "X-Pengy-Token": token,
        },
        body: JSON.stringify({ origin: activeOrigin }),
      });
      if (resp.status === 401) {
        renderPairing("Pairing token expired (daemon restarted). Paste the current token from Pengy Secrets → Settings.");
        return;
      }
      const data = await resp.json();
      if (data.locked) {
        renderMessage("Vault is locked. Press Super+P to unlock, then click Retry.", true);
        return;
      }
      if (!data.ok) {
        renderMessage(data.error || "Lookup failed.", true);
        return;
      }
      renderEntries(data.matches || data.entries || []);
    } catch (_) {
      renderMessage(
        "Pengy Secrets daemon is not running. Press Super+P to open & unlock Pengy Secrets.",
        true
      );
    }
  }

  unpairBtn.addEventListener("click", async () => {
    await storageSet({ bridgeToken: "" });
    renderPairing();
  });

  loadMatches();
})();
