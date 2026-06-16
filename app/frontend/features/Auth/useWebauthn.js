import { useCallback, useState } from "react";

function b64urlToBuffer(b64url) {
  if (typeof b64url !== "string") {
    throw new TypeError("b64url must be a string");
  }
  const base64 = b64url.replace(/-/g, "+").replace(/_/g, "/");
  const padded = base64.padEnd(base64.length + (4 - (base64.length % 4)) % 4, "=");
  const binary = atob(padded);
  const buf = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) buf[i] = binary.charCodeAt(i);
  return buf.buffer;
}

function bufToB64url(buf) {
  const bytes = new Uint8Array(buf);
  let binary = "";
  for (let i = 0; i < bytes.byteLength; i++) binary += String.fromCharCode(bytes[i]);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=/g, "");
}

function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content;
}

export function useWebauthn() {
  const isSupported = typeof PublicKeyCredential !== "undefined";
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);

  const register = useCallback(async (deviceName = null) => {
    setLoading(true);
    setError(null);
    try {
      const optRes = await fetch("/accounts/webauthn/registrations/new", {
        headers: { Accept: "application/json", "X-CSRF-Token": csrfToken() },
      });
      const options = await optRes.json();

      options.user.id = b64urlToBuffer(options.user.id);
      options.challenge = b64urlToBuffer(options.challenge);
      if (options.excludeCredentials) {
        options.excludeCredentials = options.excludeCredentials.map((c) => ({
          ...c,
          id: b64urlToBuffer(c.id),
        }));
      }

      const cred = await navigator.credentials.create({ publicKey: options });
      const payload = {
        device_name: deviceName,
        credential: {
          id: cred.id,
          rawId: bufToB64url(cred.rawId),
          type: cred.type,
          response: {
            attestationObject: bufToB64url(cred.response.attestationObject),
            clientDataJSON: bufToB64url(cred.response.clientDataJSON),
          },
        },
      };

      const res = await fetch("/accounts/webauthn/registrations", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          "X-CSRF-Token": csrfToken(),
        },
        body: JSON.stringify(payload),
      });

      if (!res.ok) {
        const data = await res.json();
        throw new Error(data.error);
      }
      return true;
    } catch (e) {
      if (e.name !== "InvalidStateError") setError(e.message);
      return false;
    } finally {
      setLoading(false);
    }
  }, []);

  const authenticate = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const optRes = await fetch("/accounts/webauthn/session/new", {
        headers: { Accept: "application/json", "X-CSRF-Token": csrfToken() },
      });
      const options = await optRes.json();
      options.challenge = b64urlToBuffer(options.challenge);

      const cred = await navigator.credentials.get({ publicKey: options });
      const payload = {
        credential: {
          id: cred.id,
          rawId: bufToB64url(cred.rawId),
          type: cred.type,
          response: {
            authenticatorData: bufToB64url(cred.response.authenticatorData),
            clientDataJSON: bufToB64url(cred.response.clientDataJSON),
            signature: bufToB64url(cred.response.signature),
            userHandle: cred.response.userHandle
              ? bufToB64url(cred.response.userHandle)
              : null,
          },
        },
      };

      const res = await fetch("/accounts/webauthn/session", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          "X-CSRF-Token": csrfToken(),
        },
        body: JSON.stringify(payload),
      });

      if (res.ok) {
        const data = await res.json();
        window.location.href = data.redirect_to;
        return true;
      } else {
        const data = await res.json();
        throw new Error(data.error);
      }
    } catch (e) {
      if (e.name !== "NotAllowedError") setError(e.message);
      return false;
    } finally {
      setLoading(false);
    }
  }, []);

  return { isSupported, loading, error, register, authenticate };
}
