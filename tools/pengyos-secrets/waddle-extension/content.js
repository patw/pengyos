// Pengy Secrets content script: click-to-fill top-level login forms only.
(function () {
  if (window.__pengySecretsContentLoaded) return;
  window.__pengySecretsContentLoaded = true;

  const api = typeof browser !== "undefined" ? browser : chrome;

  function isVisible(el) {
    if (!el || el.disabled || el.readOnly) return false;
    const style = window.getComputedStyle(el);
    if (style.display === "none" || style.visibility === "hidden") return false;
    const r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0;
  }

  function setNativeValue(input, value) {
    const proto = window.HTMLInputElement.prototype;
    const desc = Object.getOwnPropertyDescriptor(proto, "value");
    if (desc && desc.set) {
      desc.set.call(input, value);
    } else {
      input.value = value;
    }
    input.dispatchEvent(new Event("input", { bubbles: true }));
    input.dispatchEvent(new Event("change", { bubbles: true }));
  }

  function findFields() {
    const inputs = Array.from(document.querySelectorAll("input")).filter(isVisible);
    const pwField = inputs.find((el) => (el.type || "").toLowerCase() === "password") || null;

    let userField = null;
    const userTypes = new Set(["email", "text", "tel", ""]);
    if (pwField) {
      const form = pwField.form;
      const scope = form ? Array.from(form.querySelectorAll("input")).filter(isVisible) : inputs;
      const pwIdx = scope.indexOf(pwField);
      for (let i = pwIdx - 1; i >= 0; i--) {
        const t = (scope[i].type || "").toLowerCase();
        if (userTypes.has(t)) {
          userField = scope[i];
          break;
        }
      }
    } else {
      userField =
        inputs.find((el) => {
          const t = (el.type || "").toLowerCase();
          const ac = (el.autocomplete || "").toLowerCase();
          const name = ((el.name || "") + " " + (el.id || "")).toLowerCase();
          return (
            t === "email" ||
            ac.includes("username") ||
            ac.includes("email") ||
            /acct|user|email|login/.test(name)
          );
        }) || null;
    }

    return { userField, pwField };
  }

  api.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (!msg || msg.type !== "PENGY_FILL") return;
    // Never autofill cross-origin iframes.
    if (window.top !== window) {
      sendResponse({ ok: false, error: "refused in subframe" });
      return;
    }
    const { userField, pwField } = findFields();
    let filled = 0;
    if (userField && msg.username) {
      setNativeValue(userField, msg.username);
      filled++;
    }
    if (pwField && msg.password) {
      setNativeValue(pwField, msg.password);
      filled++;
    }
    sendResponse({ ok: filled > 0, filled });
  });
})();
