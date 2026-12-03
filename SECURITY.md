# Security

## Reporting a vulnerability

Please report security issues privately through GitHub: **Security > Report a vulnerability** on this repository. Do not open a public issue. You can also email amirshn@gmail.com.

Include the AgentCut version, macOS or Windows version, and steps to reproduce. You will get a reply within a few days.

## Supported versions

Only the latest release of AgentCut for Mac and AgentCut for Windows receives security fixes. Update from [Releases](https://github.com/AmirS2411/agentcut/releases).

## Security model

- The agent API listens on 127.0.0.1 only and needs the `X-AgentCut-Token` header (defends against browser requests).
- On macOS, AgentCut holds the Screen Recording, Microphone and Accessibility permissions. Since 0.1.2, every new program that calls the agent API needs the user's approval first ("Allow ... to control AgentCut?"). Approved programs are listed, and can be removed, in AgentCut > AI Agents.
- Typed text is never stored. Recordings stay on your computer.

## Advisories

- 0.1.3 (2026-12-03): no security fixes. Browser popups are closed through Accessibility (buttons only, nothing typed or read from fields).
- 0.1.2 (2026-12-02): local programs could record through AgentCut's macOS permissions without approval; a malformed local request could crash the macOS app. Fixed in AgentCut 0.1.2 for Mac. Windows 0.1.2 adds the same request hardening.
