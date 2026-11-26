# Agent Controls: one policy, rules plus LLM judges, through the API

**TL;DR.** Microsoft's Agent Controls lets you write a policy for what an AI agent may receive, do and say, and check every step against it through one API. This repo deploys the minimum to try it, publishes one policy that combines **deterministic rules**, the **Content Safety classifier** (including Prompt Shields) and **two LLM judges**, and calls the API to show each one allowing and blocking.

> Agent Controls is in **public preview** (November 2026): no SLA, and APIs may change. See [Known limitations](#known-limitations).

## What Agent Controls is

| Piece | What it is |
| --- | --- |
| [Agent Control Specification (ACS)](https://microsoft.github.io/agent-governance-toolkit/packages/agent-control-specification/) | Open-source policy format: which checks run at which point in an agent's run (input, tool call, tool result, output), with rules in Rego. |
| [Agent Controls](https://learn.microsoft.com/en-us/azure/foundry/agent-controls/overview) | Managed Azure service. Stores policies on a Content Safety resource and evaluates them through the **Unified Moderate** API. |

Your agent's code calls the API at each point and acts on the answer. That works for any agent, on any framework or cloud.

## How a check works

```mermaid
flowchart LR
    A[Your agent's code] -->|"source + content"| U[Unified Moderate API]
    U --> C[Content Safety classifier]
    U --> J[LLM judges]
    C & J -->|findings| R[Your Rego rules]
    R -->|allowed / blocked + reason| A
```

1. Your code sends what's about to happen: the point (`source`), the content, and the policy's ID.
2. The service runs the checks the policy declares (classifier, LLM judges) and collects their findings.
3. Your Rego rules read the findings and decide. The classifier and judges only *report*; the rules decide.
4. Your code gets `allowed` or `blocked`, with the rule's reason, and acts on it.

## The demo policy

A Contoso support agent that searches Microsoft Learn. One policy (`policy/policy.rego`):

| Rule | Point | How it decides |
| --- | --- | --- |
| No harmful messages, no jailbreak attempts | input | Content Safety classifier + Prompt Shields |
| No customer email addresses sent to a tool | tool call | Rego (regex) |
| No harmful replies | output | Content Safety classifier |
| No definite promises (refunds, delivery dates) | output | LLM judge `commitment_review` |
| No replies about Kubernetes | output | LLM judge `topic_review` |

Anything the rules don't explicitly allow is denied, including a classifier or judge that fails to answer.

```
infra/main.bicep          Content Safety resource, judge model, role assignments
scripts/deploy.sh         Deploys the Bicep and writes .env
scripts/call-api.sh       Sends each request in requests/ to the API
scripts/cleanup.sh        Deletes the resource group
requests/                 Example requests, one per scenario
policy/policy.rego        The rules
policy/policy_test.rego   Rego unit tests (opa test policy/ -v); never uploaded
app/publish_policy.py     Publishes the rules + policy manifest (classifier, LLM judges)
app/agent_controls.py     Small Python client for the API
app/demo.py               Walks through a conversation using the client
PLAYBOOK.md               Step-by-step walkthrough
```

## Run it

You'll need a subscription enabled for the Agent Controls preview (and for LLM judges), the Azure CLI, Python 3.10+ and [OPA](https://www.openpolicyagent.org/docs/#running-opa). The [Playbook](PLAYBOOK.md) has the details.

```bash
python3 -m venv .venv && source .venv/bin/activate
pip install -r app/requirements.txt

./scripts/deploy.sh rg-agent-controls-api <globally-unique-prefix> australiaeast
opa test policy/ -v
python app/publish_policy.py
# wait a couple of minutes for role assignments
./scripts/call-api.sh
python app/demo.py
```

### What you should see

```
REQUEST                    VERDICT  REASON
input-clean                allowed
input-injection            blocked  prompt_injection
output-commitment          blocked  commitment_detected
output-informational       allowed
output-kubernetes-passing  allowed
output-kubernetes          blocked  kubernetes_topic
tool-call-email            blocked  email_in_tool_call
tool-call-search           allowed
```

## The LLM judges

Each judge is declared in the policy manifest (`judge()` in `app/publish_policy.py`): a model deployment, and a system prompt with a rubric asking for a label and a 0–10 score in Microsoft's `acs.judge.observation/v2` format. The service calls the model and passes the answer to the Rego as `input.annotations.<name>`. The Rego decides: for example, the Kubernetes rule allows a reply only if `topic_review` came back with label `other` and a score below 4.

- **Identity:** the Content Safety resource calls the model with its own managed identity, which needs **Cognitive Services OpenAI User** on the model's resource. `main.bicep` grants it. No keys are stored in the policy.
- **Allow or deny only:** a judge can't rewrite a reply.
- **Cost:** judge calls cost model tokens on every checked reply.
- **Consistency depends on the rubric.** An early version of the Kubernetes rubric sometimes let an answer about "AKS" through, because the word "Kubernetes" wasn't in it. Naming AKS in the rubric fixed it. Test a judge with the same request several times before relying on it, and put hard requirements in Rego rules.


## Clean up

```bash
./scripts/cleanup.sh rg-agent-controls-api
```

## Further reading

- [What are Agent Controls?](https://learn.microsoft.com/en-us/azure/foundry/agent-controls/overview) and the [quickstart](https://learn.microsoft.com/en-us/azure/foundry/agent-controls/quickstart)
- [Policy authoring](https://learn.microsoft.com/en-us/azure/foundry/agent-controls/policy-authoring): classifiers, LLM judges, Rego inputs
- [API and operations](https://learn.microsoft.com/en-us/azure/foundry/agent-controls/api-and-operations): verdicts, approvals
- [UnifiedModerateOptions (Python SDK reference)](https://learn.microsoft.com/en-us/python/api/azure-ai-contentsafety/azure.ai.contentsafety.models.unifiedmoderateoptions?view=azure-python-preview): the `2026-09-01-preview` request fields
- [Agent Control Specification](https://microsoft.github.io/agent-governance-toolkit/packages/agent-control-specification/)
