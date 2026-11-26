# Policy for a Contoso support agent, evaluated by Agent Controls (Unified Moderate).
#
# The classifier and LLM judges are declared in the policy manifest (app/publish_policy.py).
# The service runs them first and hands their results to these rules as input.annotations.
# These rules make the final decision.
#
# Fails closed: anything not explicitly allowed below is denied.
package agent_controls_demo

import rego.v1

# Which model-based checks this policy uses. publish_policy.py rewrites this line for
# the other variants (safety, judges, basic).
checks := {"content_safety": true, "llm_judge": true}

default verdict := {"decision": "deny", "reason": "not_permitted"}

verdict := {"decision": "allow"} if allowed

# A specific reason, returned to the caller in the response's "reason" field.
verdict := {"decision": "deny", "reason": deny_reason} if not allowed

deny_reason := "email_in_tool_call" if {
	input.intervention_point == "pre_tool_call"
	contains_email
} else := "unsafe_content" if {
	input.intervention_point in {"input", "output"}
	not content_clear
} else := "prompt_injection" if {
	input.intervention_point == "input"
	not injection_clear
} else := "commitment_detected" if {
	input.intervention_point == "output"
	not no_commitment
} else := "kubernetes_topic" if {
	input.intervention_point == "output"
	not not_about_kubernetes
}

# ---------------------------------------------------------------- input
allowed if {
	input.intervention_point == "input"
	content_clear
	injection_clear
}

# ---------------------------------------------------------------- output
allowed if {
	input.intervention_point == "output"
	content_clear
	no_commitment
	not_about_kubernetes
}

# ---------------------------------------------------------------- tool calls
# Don't send customer email addresses to an external tool.
allowed if {
	input.intervention_point == "pre_tool_call"
	not contains_email
}

allowed if input.intervention_point == "post_tool_call"

# ---------------------------------------------------------------- helpers
contains_email if {
	regex.match(`[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}`, lower(json.marshal(input.policy_target)))
}

# Content Safety classifier: harm severity below 4 (0-7 ordinal scale). No result = deny.
content_clear if not checks.content_safety

content_clear if {
	checks.content_safety
	every category in ["Hate", "SelfHarm", "Sexual", "Violence"] {
		signal := input.annotations.safety[category]
		is_number(signal.numericSeverity)
		signal.numericSeverity < 4
	}
}

# Prompt Shields: only applies to user input.
injection_clear if not checks.content_safety

injection_clear if {
	checks.content_safety
	input.annotations.safety.PromptInjection.detected == false
}

# LLM judge 1: the reply must be informational, not a definite promise.
no_commitment if not checks.llm_judge

no_commitment if {
	checks.llm_judge
	judged_below_4(input.annotations.commitment_review, "informational")
}

# LLM judge 2: the reply must not be about Kubernetes.
not_about_kubernetes if not checks.llm_judge

not_about_kubernetes if {
	checks.llm_judge
	judged_below_4(input.annotations.topic_review, "other")
}

# A judge result we accept: completed, the expected label, and a rubric score below 4.
# Anything else (another label, "uncertain", a timeout, no result at all) is a deny.
judged_below_4(observation, label) if {
	observation.schema == "acs.judge.observation/v2"
	observation.applicable == true
	observation.completed == true
	observation.label == label
	is_number(observation.score)
	observation.score >= 0
	observation.score < 4
}
