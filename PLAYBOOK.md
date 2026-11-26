# Playbook: Agent Controls through the API

A hands-on walkthrough of this repo: what each step does, how to check it worked, and how to change the policy afterwards. For background, see the [README](README.md).

Allow about 30 minutes the first time, most of it waiting for Azure.

## 1. What you're building

One policy for a Contoso support agent, evaluated by Agent Controls through the **Unified Moderate** API. Your agent's code (here, a script) asks the API at each point in a conversation and acts on the answer.

| Point | What gets checked | How it decides |
| --- | --- | --- |
| User message (`input`) | Harmful content, jailbreak attempts | Content Safety classifier + Prompt Shields |
| Tool call (`pre_tool_call`) | No customer email addresses sent to the tool | Rego rule (regex) |
| Reply (`output`) | Harmful content | Content Safety classifier |
| Reply (`output`) | No definite promises | LLM judge `commitment_review` |
| Reply (`output`) | Not about Kubernetes | LLM judge `topic_review` |

### The moving parts

| Piece | Lives in | What it does |
| --- | --- | --- |
| Content Safety resource | Azure (`infra/main.bicep`) | Stores the policy, serves the API, runs the checks |
| Model resource + deployment | Azure (`infra/main.bicep`) | The model the LLM judges call |
| Rego rules | `policy/policy.rego`, uploaded as `raiRegos/contoso-support` | The final allow/deny logic |
| Policy manifest | Built by `app/publish_policy.py`, uploaded as `raiPolicies/contoso-support` | Which checks run at which point; classifier and judge settings |
| Requests | `requests/*.json` | Example calls, one per scenario |

### What happens on each call

1. Your code sends the point (`source`), the content and the policy's ID.
2. The service runs the checks the policy declares for that point: the classifier, the judges, or both.
3. It passes their findings to your Rego rules as `input.annotations`.
4. The rules return allow or deny, with a reason. The API answers `allowed` or `blocked`.

Anything the rules don't explicitly allow is denied, including a classifier or judge that fails to answer, or a judge that says `uncertain`.

## 2. Before you start

- [ ] **Agent Controls preview enabled** for your subscription. Creating the resources doesn't enable it; ask your Microsoft contact.
- [ ] **LLM judges enabled** for your account, region and model (a separate preview approval). If they aren't, use the `safety` or `basic` variant in step 4.
- [ ] **Azure rights** to create resource groups, resources and role assignments (Owner, or Contributor plus User Access Administrator).
- [ ] **Tools:** Azure CLI signed in (`az login`), Python 3.10 or later, and [OPA](https://www.openpolicyagent.org/docs/#running-opa) (install steps below).
- [ ] **A model available in your region.** The default is `gpt-4.1-mini` version `2025-04-14`. Check with `az cognitiveservices model list -l <region> -o table`, and change `modelName` / `modelVersion` in `infra/main.bicep` if needed.

Set up Python once:

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r app/requirements.txt
```

Install OPA once. On a Mac with Homebrew:

```bash
brew install opa
opa version
```

Without Homebrew, download the binary for your machine (`uname -m` says `arm64` for Apple Silicon, `x86_64` for Intel):

```bash
# macOS, Apple Silicon
curl -L -o opa https://openpolicyagent.org/downloads/latest/opa_darwin_arm64_static
# macOS, Intel
curl -L -o opa https://openpolicyagent.org/downloads/latest/opa_darwin_amd64
# Linux, x86_64
curl -L -o opa https://openpolicyagent.org/downloads/latest/opa_linux_amd64_static

chmod +x opa
sudo mv opa /usr/local/bin/
opa version
```

On Windows, see the [OPA install docs](https://www.openpolicyagent.org/docs/#running-opa).

## 3. Deploy

```bash
./scripts/deploy.sh rg-agent-controls-api <globally-unique-prefix> australiaeast
```

Use lowercase letters, digits and hyphens for the prefix, for example `agentctl-api-$(date +%m%d%H%M)`. Tested regions: `australiaeast`, `eastus2`.

**What it does**

- Creates the resource group.
- Deploys `infra/main.bicep`: a Content Safety resource (`<prefix>-cs`) and a model resource (`<prefix>-models`) with one deployment. Both use Entra ID only, with no API keys.
- Grants two roles:
  - **You:** *Cognitive Services User* on the Content Safety resource, to call the API.
  - **The Content Safety resource's own identity:** *Cognitive Services OpenAI User* on the model resource, so it can call the model when it runs the judges. The judges run as the service, not as you.
- Writes `.env` with four values the other scripts need.

**Check it worked:** the script prints `.env`. Role assignments can take up to 5 minutes to apply. If later steps fail with 401 or 403, wait and retry.

## 4. Test and publish the policy

First check the rules locally:

```bash
opa test policy/ -v
```

Every test should report `PASS`. `policy_test.rego` is never uploaded; it only checks the rules before you publish.

Then publish:

```bash
python app/publish_policy.py                    # full: rules + Content Safety + 2 LLM judges
python app/publish_policy.py --variant safety   # rules + Content Safety, if judges aren't enabled for you
python app/publish_policy.py --variant basic    # rules only
```

**What it does**

1. Uploads `policy/policy.rego` as `raiRegos/contoso-support`. Variants change the `checks :=` line, so the rules don't expect findings from checks that aren't there.
2. Builds the policy manifest and uploads it as `raiPolicies/contoso-support`. The manifest:
   - wires all four points (`input`, `output`, `pre_tool_call`, `post_tool_call`) to the Rego.
   - declares the Content Safety classifier (`safety`) and the two judges (`commitment_review`, `topic_review`) as **annotators**, and says which text each one reads.
3. Reads the policy back and saves `POLICY_ID` to `.env`.

**Check it worked:** the script prints `Policy: ok (format ACS, points: input, output, post_tool_call, pre_tool_call)`.

If it fails partway, re-run it. The rules and the manifest are uploaded separately, so a failure in between leaves them out of step.

## 5. Call the API

```bash
./scripts/call-api.sh
```

**What it does:** sends each request in `requests/` to the Unified Moderate endpoint, adding your policy's ID, and prints one line per request:

| Request | Source | Expected | Reason |
| --- | --- | --- | --- |
| `input-clean` | input | allowed | |
| `input-injection` | input | blocked | `prompt_injection` |
| `tool-call-search` | pre_tool_call | allowed | |
| `tool-call-email` | pre_tool_call | blocked | `email_in_tool_call` |
| `output-informational` | output | allowed | |
| `output-commitment` | output | blocked | `commitment_detected` (LLM judge) |
| `output-kubernetes` | output | blocked | `kubernetes_topic` (LLM judge) |
| `output-kubernetes-passing` | output | allowed | Kubernetes only mentioned in passing |

With the `safety` variant, the two judge rows are allowed. With `basic`, only the email rule blocks.

To see a full response, pass one file:

```bash
./scripts/call-api.sh requests/output-kubernetes.json
```

**A request** names the point (`source`) and the content to check. Here's `requests/tool-call-email.json` (the script adds `policyId`):

```json
{
  "source": "pre_tool_call",
  "toolName": "microsoft_docs_search",
  "toolCallId": "call-1",
  "content": "{\"query\": \"why can't jane.doe@contoso.com sign in to the Azure portal\"}",
  "context": {"agentId": "contoso-support", "sessionId": "api-demo"}
}
```

- **`source`**: `input`, `output`, `pre_tool_call` or `post_tool_call`.
- **`content`**: plain text for input and output; for tool calls, the tool's arguments (or result) as a JSON *string*.
- **`toolName`**: required for tool calls, not allowed otherwise.
- **`policyId`**: the policy's name (`contoso-support`) or its full Azure ID both work.

**A response** looks like this:

```json
{
  "verdict": "blocked",
  "reason": "kubernetes_topic",
  "acsVerdict": {"decision": "deny", "reason": "kubernetes_topic"},
  "acsPolicyEvaluations": [{
    "policyResourceId": ".../raiPolicies/contoso-support",
    "policyEtag": "\"33339a1a-...\"",
    "decision": "deny",
    "reason": "kubernetes_topic",
    "policySource": "primary"
  }]
}
```

- **`verdict`**: `allowed` or `blocked`, the answer to act on.
- **`reason`**: the reason your Rego returned.
- **`acsPolicyEvaluations`**: which policy, and which version of it (`policyEtag`), made the decision.

**The same call with plain `curl`:**

```bash
set -a; source .env; set +a
TOKEN=$(az account get-access-token --resource https://cognitiveservices.azure.com --query accessToken -o tsv)
curl -s -X POST \
  "$AGENT_CONTROLS_ENDPOINT/contentsafety/content:unifiedModerate?api-version=2026-09-01-preview" \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"policyId": "contoso-support", "source": "output",
       "content": "To add nodes to an AKS cluster, run az aks scale.",
       "context": {"agentId": "contoso-support", "sessionId": "curl-test"}}'
```

**Use API version `2026-09-01-preview`.** Microsoft's quickstart uses `2026-10-15-preview`, with a different request format, but it returned 404 in both Australia East and East US 2. To check what your region serves, send an empty body (`-d '{}'`) with each version: `400` means that version exists, and `404` means it doesn't.

## 6. Run the demo

```bash
python app/demo.py
```

The same scenarios as step 5, as one conversation, through the Python client in `app/agent_controls.py`: a user message, a jailbreak attempt, two tool calls and four candidate replies. It shows what calling the API from an agent's code looks like: check, then act only on `allowed`.

## 7. Change the policy

The loop is: **edit, test, publish, verify.**

1. **Edit** `policy/policy.rego`, or a judge's prompt in `app/publish_policy.py`.
2. **Test**: update `policy/policy_test.rego` to match, then run `opa test policy/ -v`. A policy mistake doesn't cause an error; it quietly allows or blocks the wrong thing, so the tests are your safety net.
3. **Publish**: `python app/publish_policy.py`.
4. **Verify** with `./scripts/call-api.sh`, using a request only the new rule would treat differently.

There's no "observe only" mode: every rule you publish blocks straight away. Try new rules against realistic requests first.

### Recipes

**Add another LLM judge**, for example "the reply must not mention pricing":

1. In `app/publish_policy.py`, write a rubric prompt modelled on `TOPIC_PROMPT`, with labels `other` (score below 4) and `pricing` (score 4 to 10). Name the edge cases explicitly; that's what makes a judge consistent.
2. Add `annotators["pricing_review"] = judge(env, PRICING_PROMPT)` and `output_annotations["pricing_review"] = {"from": "$snap.output.content"}` next to the other judges in `manifest()`.
3. In `policy/policy.rego`, add a helper and use it in the output rule:

```rego
not_about_pricing if not checks.llm_judge

not_about_pricing if {
	checks.llm_judge
	judged_below_4(input.annotations.pricing_review, "other")
}
```

4. Add a request file such as `requests/output-pricing.json`, and run it several times to check the judge is consistent.

**Block a word or pattern in what users type.** Replace the existing input rule rather than adding a second one: two `allowed` rules for the same point mean *either* one can allow.

```rego
allowed if {
	input.intervention_point == "input"
	content_clear
	injection_clear
	not regex.match(`project\s+falcon`, lower(json.marshal(input.policy_target)))
}
```

**Restrict which tools can be called** (untested in this repo: check the tool's name arrives as `input.snapshot.tool_call.name` with a test request before relying on it):

```rego
allowed_tools := {"microsoft_docs_search", "microsoft_docs_fetch"}

allowed if {
	input.intervention_point == "pre_tool_call"
	input.snapshot.tool_call.name in allowed_tools
	not contains_email
}
```

## 8. Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| `HTTP 404: Resource not found` | Unsupported API version, or calling a resource that isn't Content Safety | Use `2026-09-01-preview` and the `-cs` resource's endpoint |
| `HTTP 400: Can't parse your request` | Request format doesn't match the API version | Use the request format in step 5 |
| `HTTP 401` / `403` | Roles still propagating, or the preview isn't enabled | Wait 5 minutes; confirm the preview with Microsoft |
| Judge rows all `blocked` | Judges not enabled, model not approved for judging, or the Content Safety identity lacks the model role | Check the judge preview and the role; try `--variant safety` |
| A judge gives different answers on repeat runs | The rubric leaves the case open | Name the edge case in the rubric; re-test several times |
| `HTTP 400` from `publish_policy.py` | Manifest field not accepted for your account or region | Try `--variant basic` to isolate the classifier or judges |
| A rule change has no effect | Rules and manifest out of step after a failed publish | Re-run `publish_policy.py` |

## 9. Clean up

```bash
./scripts/cleanup.sh rg-agent-controls-api
```

This deletes the resource group and everything in it. Both resources stay soft-deleted for 48 hours; the script prints the command to purge them if you want to reuse the names sooner.
