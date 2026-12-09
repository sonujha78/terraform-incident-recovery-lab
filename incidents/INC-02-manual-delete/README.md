# INC-02: Resource deleted by hand

**Symptom:** capacity alert, slow site under load. The site may still answer because the proxy
skips a dead node, so users do not always see errors.

## Runbook
1. `make detect`: one app container is missing, and the plan shows it will be created.
2. Confirm it is not intended: is the node in the code (`app_node_count`)? Yes, so Terraform owns it.
3. Fix: `make apply`. Terraform recreates only the missing container.
4. `make verify INC=INC-02`.

## Prevention
Limit who can change infrastructure outside Terraform. Run drift checks on a schedule.
