# wazuh-lkrg

![Wazuh](https://img.shields.io/badge/wazuh-4.14-005571)
![LKRG](https://img.shields.io/badge/LKRG-1.0.1-informational)
![Type](https://img.shields.io/badge/type-decoders%20%26%20rules-blue)
![License](https://img.shields.io/badge/license-MIT-green)

Wazuh decoders and rules for [LKRG (Linux Kernel Runtime Guard)](https://lkrg.org/). LKRG reports
kernel integrity violations and exploitation attempts through the kernel log; these files turn
those messages into Wazuh alerts with severity, MITRE ATT&CK mapping and extracted fields.

Tested with LKRG 1.0.1 on Ubuntu 24.04 (kernel 6.8) and Wazuh manager 4.14.11.

## Files

| File | Content |
|---|---|
| `lkrg_decoders.xml` | Child decoders of the built-in `kernel` decoder, extract `lkrg.*` fields |
| `lkrg_rules.xml` | Rules 130070–130085, children of built-in rule 5100 (kernel messages) |
| `tests/samples.tsv` | Log lines with the expected rule ID and level |
| `tests/run-logtest.sh` | Loads both files into a throwaway `wazuh/wazuh-manager` container and checks every sample with `wazuh-logtest` |

## Install

On the Wazuh manager (the master node in a cluster; workers receive the files through cluster sync):

```bash
cp lkrg_decoders.xml /var/ossec/etc/decoders/
cp lkrg_rules.xml /var/ossec/etc/rules/
chown wazuh:wazuh /var/ossec/etc/decoders/lkrg_decoders.xml /var/ossec/etc/rules/lkrg_rules.xml
systemctl restart wazuh-manager
```

The agent has to collect the kernel log: `journald`, `/var/log/kern.log` or `/var/log/syslog`.
The samples cover both the rsyslog RFC 3339 timestamp and the classic `Mmm dd hh:mm:ss` format.

Rule IDs 130070–130085 must be free in your ruleset. Check before installing:

```bash
grep -rE 'id="1300(7[0-9]|8[0-5])"' /var/ossec/ruleset/rules /var/ossec/etc/rules
```

## Test

```bash
./tests/run-logtest.sh          # needs Docker; WAZUH_IMAGE overrides the image
```

Expected output: `pass=25 fail=0`.

## What gets detected

LKRG writes every message as `LKRG: <SEVERITY>: <text>`
(`src/modules/print_log/p_lkrg_print_log.h`). `ALERT` messages carry a second keyword:
`DETECT` (violation found), `BLOCK` (violation stopped) or `ALLOW` (violation found and accepted
because enforcement is set to log only).

| Message | Rule | Level | MITRE |
|---|---|---|---|
| any `LKRG: <SEVERITY>:` line | 130070 | 0 | — |
| `ALERT: DETECT: Task:` (credentials, seccomp, stack, addr_limit) | 130081 | 14 | T1068 |
| `ALERT: DETECT:` (kernel text/rodata hash, module list, hidden module, CPU, SELinux, kprobes) | 130082 | 14 | T1014 |
| `ALERT: BLOCK:` | 130083 | 13 | T1068 |
| `ALERT: ALLOW:` | 130084 | 13 | T1068 |
| `ALERT:` with any other text | 130074 | 12 | — |
| `FATAL:` | 130071 | 12 | — |
| `FAULT:` | 130072 | 10 | — |
| `DYING:` (unload or failed init) | 130073 | 8 | T1562.001 |
| `STATE: Changing '<x>_enforce'` or `'<x>_validate'` | 130085 | 8 | T1562.001 |
| `STATE:` other changes | 130076 | 5 | — |
| `ISSUE:` | 130075 | 5 | — |
| `WATCH:` | 130077 | 3 | — |
| `ALIVE:` | 130078 | 3 | — |
| `DEBUG:` / `FLOOD:` | 130079 / 130080 | 0 | — |

Decoded fields: `lkrg.severity`, `lkrg.action` (`DETECT`/`BLOCK`/`ALLOW`), `lkrg.subsystem`
(`Task`, `Kernel`, `CPU`, `SELinux`, `UMH`, `Module`, …), `lkrg.pid`, `lkrg.process`, and for
setting changes `lkrg.parameter`, `lkrg.old_value`, `lkrg.new_value`.

## Behaviour worth knowing

Verified against the LKRG 1.0.1 source and on a live host:

- `ALERT` messages are always printed. Every other severity is printed only when allowed by
  `lkrg.log_level`, default 3: `ALIVE`, `STATE`, `DYING`, `FAULT`, `FATAL` and `ISSUE` show up,
  `WATCH` needs level 4, `DEBUG` and `FLOOD` need a debug build.
- Loading a DKMS-built LKRG module that is not signed with a key the kernel trusts logs
  `lkrg: module verification failed: signature and/or required key missing - tainting kernel`.
  Wazuh's built-in rule 5132 (level 11, "Unsigned kernel module was loaded", T1547.006) fires on
  it at every load. That line is the kernel module loader, not LKRG, and these rules leave it alone.
- On a host without OverlayFS, every load logs two `ISSUE` lines about
  `ovl_dentry_is_whiteout`. LKRG itself says this is expected (rule 130075, level 5).
- With the defaults `kint_enforce=2`, `smep_enforce=2` and `smap_enforce=2`, a violation prints
  `LKRG: ALERT: BLOCK: …` and then panics the kernel, so that line may never reach the manager.
  For a first rollout, load LKRG in log-only mode (for example `kint_enforce=1 pint_enforce=0
  pcfi_enforce=0 umh_enforce=0 smep_enforce=1 smap_enforce=0` in `/etc/modprobe.d/lkrg.conf`)
  and watch for 130084 (`ALERT: ALLOW:`) before tightening.
- If the agent reads `/var/log/kern.log`, `/var/log/syslog` and `journald` at the same time, each
  LKRG line arrives up to three times.
- The decoders sit next to the built-in `kernel` children (iptables, Shorewall and others) without
  changing how those decode; the test compared real kernel and Shorewall lines with and without
  these files.

## Credits

- Adam 'pi3' Zabrocki — LKRG author ([pi3.com.pl](http://pi3.com.pl))
- [LKRG project](https://lkrg.org/), Openwall
