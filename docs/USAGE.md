# Plan a job around the next reset

A Mac can have ample memory while an account is almost out of credits. **Agents → Sessions** shows the latest reported limits beside the sessions' context. The meter describes a session. A limit describes the account or model group paying for work. A percentage on a subscription row is the amount **used**, and the small mark shows how much of its time has passed.

## Choose a source

Choose **Settings → AI tools → AI sources**. **Connect** shows exactly what a source reads. For Codex, Antigravity or Copilot, choose **Check once** or **Allow automatic**. Both use your existing signed-in command-line client and may contact the provider. Automatic checks start only after a successful reading and repeat every 30 minutes while TheGuard runs. Local models use loopback every 15 seconds. **Manage → Disconnect** stops future checks and preserves earlier readings.

On Windows and Linux, open **Settings → Subscriptions**. The same three providers have **Check once** and **Allow automatic**, with the same rules, and **Stop checking** ends it. This needs Python 3.9 or later. Everything else here arrives through [scripts](#use-a-local-report).

![Example of the Codex usage permission](pictures/agents-source.png)

**Import a file** is only for providers that can't be asked. It reads one local quota report up to 1 MB without enabling automatic checks. Select a supported provider report, never a credential file. Gemini uses imports. Missing clients, expired sign-ins and approvals must be handled in the relevant provider or app. TheGuard does not install clients, grant trust, buy credits or collect passwords.

| Source | What to expect |
| --- | --- |
| Codex | The installed [app server](https://developers.openai.com/codex/app-server/) returns ChatGPT-backed quota windows and resets. One account can report only a weekly window or several groups. This doesn't cover every ChatGPT feature. |
| Claude Code | The optional [status line](https://code.claude.com/docs/en/statusline) supplies five-hour and seven-day limits or a gateway spend limit when available. If you already have a status line, forward a copy as described in [Agent health](HEALTH.md). Reports can omit limits even when context is available. |
| Antigravity | You don't need a file. TheGuard asks the [agy command-line tool](https://antigravity.google/docs/cli/commands/usage/), which uses its own sign-in, for the five-hour and weekly limits. Forwarding [status line JSON](https://antigravity.google/docs/cli/statusline/) also works. The desktop MCP connection handles memory requests independently. A Claude model billed by Antigravity belongs under Antigravity. |
| GitHub Copilot | The GitHub CLI asks GitHub for your plan's monthly allowance, what is left and when it resets. This also works when an organization pays for your seat. GitHub doesn't document that address, so it can change. If it does, TheGuard reads the [billing report](https://docs.github.com/en/rest/billing/usage) instead, which shows credits used but not what is left. The billing report needs GitHub's `user` permission, which `gh` doesn't ask for by itself: run `gh auth refresh -h github.com -s user`. Every tool that uses your `gh` sign-in can then read and change your GitHub profile. Organization permissions may prevent access. |
| Gemini | Import reported quota buckets locally. Token counts alone cannot establish a remaining allowance. |
| Ollama and llama.cpp | Enable either loopback collector to sample local model activity roughly every 15 seconds. See [local models](HEALTH.md). These rows have no subscription charge estimate. |

A **CLI unavailable** result means the helper couldn't find the executable in the user's local bin, the Antigravity and Gemini folders or standard Homebrew paths. Windows and Linux also search PATH, and Linux the usual Node folders. Check the provider's Usage view before installing anything. If a service returns an unfamiliar format, the app reports missing data. A failed refresh leaves the previous reading and its original timestamp intact.

## Use a local report

On Windows and Linux, other reports come in through the helper. Run the helper from the checkout with Python 3.9 or newer. These examples use synthetic input or invoke a signed-in client on request.

```sh
python3 -I -B integrations/budgets.py Codex --refresh
python3 -I -B integrations/budgets.py Antigravity --refresh
python3 -I -B integrations/budgets.py Copilot --refresh
printf '%s\n' '{"quota":{"gemini-weekly":{"remaining_fraction":0.8,"reset_in_seconds":7200}}}' |
  HOME="$(mktemp -d)" python3 -I -B integrations/budgets.py Gemini --slot work
```

The last example uses a temporary home for its test data. The collector accepts Claude status lines and Codex account updates independently of session events. It accepts Google quota maps and bucket lists with remaining fractions or amounts. It never treats token counts, used credits or elapsed time as an observed percentage.

The account slots are **default**, **work** and **personal**. Normal refreshes and forwarded health events use default. Assign separate slots to separately supplied account feeds. TheGuard does not inspect email addresses or detect account changes. Refresh after switching accounts. Reports for the same provider, slot, bucket and window replace one another, even when multiple agents use them.

## Coordinate work

With **Give connected agents quota advice and startup warnings** switched on (**Give agents quota advice** on Windows and Linux), a [claim](AGENTS.md#check-before-starting) can ask about a named billing pool. Resource clients can learn a status, suggested bid, reset time, recommended alternative and, on Mac, whether a requested tool recently failed repeatedly. The exact balance stays out of the MCP response. Leave this switch off to keep those signals out of agent replies.

The default reserve is 10%. Pick a different reserve or select providers that can be suggested as alternatives. TheGuard never moves a job, changes a model, buys credits or enables paid overages. Confirm any switch yourself.

**Adjust bids** is a separate choice. Both are on unless you turned them off. On Windows and Linux, installs from before this change keep what their settings file says. New requests naming a provider at or below the reserve bid half as much. With zero remaining, they receive **defer** without a reservation. A forecast of exhaustion before reset also halves a bid. This applies to participating claims. It cannot intercept arbitrary model calls or stop a provider billing the account.

For bids, a reading expires after an hour or at reset, whichever comes first. The screens keep the last reading until its reset and say how old it is. An unknown allowance leaves bids unchanged. Supplying a model group avoids ambiguity when groups have independent quotas.

**Earlier readings**, on Mac, displays recent samples from the same window. A forecast requires a known reset and at least three non-increasing balance readings spanning 20 minutes with two percentage points of consumption. It projects the observed pace forward. Changes in workload, caching and provider accounting can invalidate that estimate.

## Investigate repeated failures

The Mac scans recent user crash reports for failures within ten seconds of process launch. It groups matching signals, known launchers and startup classifications within one hour. Nearby memory pressure readings are included when available. A Blender Metal signature points to [the missing GPU check in Blender 5.3.0](https://github.com/blender/blender/blob/v5.3.0/source/blender/gpu/metal/mtl_backend.mm#L412-L416). A matching stack cannot establish that a particular sandbox rule caused it.

Only client-reported progress can identify possible stalls. Ten minutes with an open operation and no reported progress warrants review. More than 10,000 reported tokens since the last success can flag a possible loop. Check for legitimate long work before taking action. TheGuard does not terminate a job on those signals.
