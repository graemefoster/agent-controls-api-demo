"""
Minimal Agent Controls client: ask the service (Unified Moderate) whether something an
agent is about to receive, do or say is allowed.

Call it from your agent's code at each point: before the model sees user input, before a
tool runs, and before a reply is shown. Act only on "allowed".

Uses Unified Moderate 2026-09-01-preview, the version Australia East serves:
  {"policyId", "source", "content", "toolName"?, "context"} -> {"verdict": "allowed"|"blocked", ...}

Fails closed: an error, timeout or unexpected answer counts as a block.
"""
import json
import urllib.error
import urllib.request
import uuid
from dataclasses import dataclass

from azure.identity import DefaultAzureCredential

API_VERSION = "2026-09-01-preview"
SCOPE = "https://cognitiveservices.azure.com/.default"


@dataclass
class Decision:
    allowed: bool
    reason: str = ""


class AgentControls:
    def __init__(self, endpoint: str, policy_id: str, agent_id: str, timeout_s: float = 30):
        self.url = f"{endpoint.rstrip('/')}/contentsafety/content:unifiedModerate?api-version={API_VERSION}"
        self.policy_id = policy_id
        self.agent_id = agent_id
        self.timeout_s = timeout_s
        self.credential = DefaultAzureCredential()

    def check_input(self, text: str, session_id: str = "") -> Decision:
        return self._decide({"source": "input", "content": text}, session_id)

    def check_output(self, text: str, session_id: str = "") -> Decision:
        """Runs the classifier and both LLM judges on a reply."""
        return self._decide({"source": "output", "content": text}, session_id)

    def check_tool_call(self, tool_name: str, args: dict, session_id: str = "") -> Decision:
        """Call before running a tool your own code executes. Run it only if .allowed."""
        return self._decide({"source": "pre_tool_call", "toolName": tool_name,
                             "content": json.dumps(args)}, session_id)

    # ------------------------------------------------------------ internals
    def _decide(self, request: dict, session_id: str) -> Decision:
        body = {"policyId": self.policy_id, **request,
                "context": {"agentId": self.agent_id, "sessionId": session_id or str(uuid.uuid4())}}
        try:
            result = self._post(body)
        except Exception as e:  # fail closed
            return Decision(False, f"evaluation_failed: {e}")
        reason = result.get("reason") or (result.get("acsVerdict") or {}).get("reason") or ""
        return Decision(result.get("verdict") == "allowed", reason)

    def _post(self, body: dict) -> dict:
        token = self.credential.get_token(SCOPE).token
        request = urllib.request.Request(
            self.url, method="POST", data=json.dumps(body).encode(),
            headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json",
                     "Accept": "application/json"},
        )
        try:
            with urllib.request.urlopen(request, timeout=self.timeout_s) as response:
                return json.loads(response.read())
        except urllib.error.HTTPError as e:
            body = e.read().decode(errors="replace")[:300]
            raise RuntimeError(f"HTTP {e.code}: {body}") from None
