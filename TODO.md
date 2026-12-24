# TODO

## Device Flow + QR Code Authentication

**Status**: Research complete. Using GitHub OAuth Device Authorization Flow (RFC 8628).

**OAuth App**: `123os-install` registered at github.com/settings/developers
**Client ID**: (add to install.sh)

### Implementation Tasks

- [ ] Add `qrencode` dependency check (install if missing)
- [ ] Implement GitHub device flow API call to `/login/device/code`
- [ ] Generate QR code from `verification_uri_complete`
- [ ] Display QR code in terminal (Unicode/ANSI)
- [ ] Display fallback user code as text
- [ ] Implement polling loop to `/login/oauth/access_token`
- [ ] Extract and use access token for git clone (instead of PAT/SSH)
- [ ] Remove HTTPS PAT and SSH key auth options (replaced by device flow)
- [ ] Test on fresh systems (Ubuntu, Fedora, macOS, etc.)
- [ ] Update README with new device flow auth explanation
