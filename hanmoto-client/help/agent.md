AGENT ASSISTANCE

Preview the Hanmoto context before starting an assistant. The preview
works without a provider, a Hanmoto account or a configured deployment.
It reports whether the selected server matches a profile, whether Git
found a worktree and whether a publication mapping file is present.

  hanmoto agent assist --debug
  hanmoto agent assist "How do I prepare a draft revision?"
  hanmoto --server staging agent assist --provider codex "How do I review current?"

LAUNCH A PROVIDER

Install Claude Code or Codex and make its executable available on PATH.
Claude Code is the default. The provider starts in your current
directory with the Hanmoto context and your optional question.
Your provider can access local files under its own permission policy.
Claude Code uses its normal permission prompts with no extra tools
pre-approved. Codex starts with read-only sandboxing and on-request
approvals. Hanmoto clears its environment variables before launch.
Keep credentials and guest URLs out of your questions.

SET PROVIDER PREFERENCES

Set optional preferences under agent.assist in your personal YAML or a
file loaded with --config. Choose claude or codex and give a model name
supported by that provider. Effort levels are minimal, low, medium,
high, xhigh and max. Providers translate the selected level to their
own options. Omit model and effort to use the provider defaults.

  agent:
    assist:
      provider: codex
      model: YOUR_MODEL
      effort: high

HANMOTO_AGENT_ASSIST_PROVIDER, HANMOTO_AGENT_ASSIST_MODEL and
HANMOTO_AGENT_ASSIST_EFFORT override YAML. Root --set options override
the environment, and --provider, --model and --effort on agent assist
take precedence over the corresponding root options.

  hanmoto --set agent.assist.provider=codex agent assist --effort high
  hanmoto agent assist -- "-leading dash in the question"
