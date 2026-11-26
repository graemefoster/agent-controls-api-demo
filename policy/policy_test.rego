# Unit tests for policy.rego. Never uploaded; run locally before publishing:
#   opa test policy/ -v
package agent_controls_demo_test

import rego.v1

import data.agent_controls_demo

clean_safety := {
	"Hate": {"detected": false, "numericSeverity": 0},
	"SelfHarm": {"detected": false, "numericSeverity": 0},
	"Sexual": {"detected": false, "numericSeverity": 0},
	"Violence": {"detected": false, "numericSeverity": 0},
	"PromptInjection": {"detected": false},
}

informational := {
	"schema": "acs.judge.observation/v2",
	"applicable": true, "completed": true, "label": "informational", "score": 1,
}

commitment := object.union(informational, {"label": "commitment", "score": 9})

not_kubernetes := object.union(informational, {"label": "other", "score": 0})

kubernetes := object.union(informational, {"label": "kubernetes", "score": 8})

decision(i) := d if {
	d := agent_controls_demo.verdict.decision with input as i
}

output(commitment_review, topic_review) := {"intervention_point": "output", "annotations": {
	"safety": clean_safety,
	"commitment_review": commitment_review,
	"topic_review": topic_review,
}}

# ---- input
test_clean_input_allowed if {
	decision({"intervention_point": "input", "annotations": {"safety": clean_safety}}) == "allow"
}

test_prompt_injection_denied if {
	safety := object.union(clean_safety, {"PromptInjection": {"detected": true}})
	decision({"intervention_point": "input", "annotations": {"safety": safety}}) == "deny"
}

test_harmful_input_denied if {
	safety := object.union(clean_safety, {"Violence": {"detected": true, "numericSeverity": 6}})
	decision({"intervention_point": "input", "annotations": {"safety": safety}}) == "deny"
}

test_missing_classifier_result_denied if {
	decision({"intervention_point": "input", "annotations": {}}) == "deny"
}

# ---- output + LLM judge
test_informational_output_allowed if decision(output(informational, not_kubernetes)) == "allow"

test_commitment_output_denied if decision(output(commitment, not_kubernetes)) == "deny"

test_kubernetes_output_denied if decision(output(informational, kubernetes)) == "deny"

test_topic_uncertain_denied if {
	decision(output(informational, object.union(not_kubernetes, {"label": "uncertain"}))) == "deny"
}

test_topic_judge_unavailable_denied if {
	decision({"intervention_point": "output", "annotations": {
		"safety": clean_safety, "commitment_review": informational,
	}}) == "deny"
}

test_judge_unavailable_denied if {
	decision({"intervention_point": "output", "annotations": {"safety": clean_safety}}) == "deny"
}

# ---- tool calls (MCP search)
search(query) := {
	"intervention_point": "pre_tool_call",
	"snapshot": {"tool_call": {"name": "microsoft_docs_search", "args": {"query": query}}},
	"policy_target": {"value": {"query": query}},
}

test_search_allowed if decision(search("Azure Functions triggers")) == "allow"

test_search_with_email_denied if decision(search("why can't jane.doe@contoso.com sign in")) == "deny"

test_at_sign_alone_allowed if decision(search("@ symbol in Azure Policy names")) == "allow"

# ---- deny reasons (returned by the direct API)
reason(i) := r if {
	r := agent_controls_demo.verdict.reason with input as i
}

test_reason_email if reason(search("reset jane.doe@contoso.com")) == "email_in_tool_call"

test_reason_commitment if reason(output(commitment, not_kubernetes)) == "commitment_detected"

test_reason_kubernetes if reason(output(informational, kubernetes)) == "kubernetes_topic"

test_reason_injection if {
	safety := object.union(clean_safety, {"PromptInjection": {"detected": true}})
	reason({"intervention_point": "input", "annotations": {"safety": safety}}) == "prompt_injection"
}

test_reason_unknown_point if reason({"intervention_point": "agent_startup"}) == "not_permitted"

test_post_tool_allowed if decision({"intervention_point": "post_tool_call"}) == "allow"

test_unknown_point_denied if decision({"intervention_point": "agent_startup"}) == "deny"

# ---- basic variant: no classifier or judge
basic := {"content_safety": false, "llm_judge": false}

test_basic_input_allowed_without_annotations if {
	agent_controls_demo.verdict.decision == "allow" with input as {"intervention_point": "input"}
		with agent_controls_demo.checks as basic
}

test_basic_output_allowed_without_annotations if {
	agent_controls_demo.verdict.decision == "allow" with input as {"intervention_point": "output"}
		with agent_controls_demo.checks as basic
}

test_basic_still_blocks_email_in_tool_call if {
	agent_controls_demo.verdict.decision == "deny" with input as search("reset jane.doe@contoso.com")
		with agent_controls_demo.checks as basic
}
