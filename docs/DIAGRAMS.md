# Diagrams

These nine images explain the case in pictures. They are drawn from the same evidence as the rest of the repository, but they are explanatory diagrams, not terminal output. For the captured command output, see [PROOF.md](PROOF.md).

## 1. The simple story

![Four steps from a weak PCIe link to a platform reset](diagrams/00-simple-story.png)

Start here. Four steps explain the whole case:

1. The link between the GPU and the AMD chip is at the edge of its electrical limit.
2. Damaged packets are retried automatically, so the laptop usually keeps running.
3. Sometimes a packet cannot be repaired.
4. The AMD data fabric resets the whole laptop to protect data integrity. The reset code is `0x08000800`.

The bottom strip connects the mechanism to what a user sees: two to five boot attempts, Windows Automatic Repair, and logs that often end before the reset. A compact banner version of this story appears at the top of the README.

## 2. Where the problem is

![Only the GPU link reports errors; SSD, Wi-Fi, and Ethernet are clean](diagrams/07-fault-chain.png)

The fault sits on one link. The GPU and the AMD chip are both healthy enough to report the problem, and every other device reports zero errors. The GPU link produced 22,333 AER reports in the retained logs. The SSD, Wi-Fi, and Ethernet produced none.

That is why a driver update, a Windows reinstall, or a filesystem repair does not help. The failing path is the physical link between the GPU and the AMD chip.

## 3. Shut down versus restart

![A clean shut down compared with a crashing restart](diagrams/08-halt-vs-reboot.png)

Both transitions ran on the same driver and the same cmdline. A shut down quiets the link before power is removed, and the next start reports the clean ACPI marker `0x00300800`. A restart resets the AMD chip while the GPU still holds the link open. The link glitches during that reset, and the next start reports `0x08000800`.

The difference is the transition, not the operating system. It is also why the ASPM change fixed the shut down path but not boot or restart.

## 4. What happens at each stage

![Five stages: cold boot, warm reboot, idle, shut down, and Windows boot](diagrams/14-stage-map.png)

The five transitions in one view. Cold boot trains the link from scratch, warm reboot resets the chip under a live link, idle keeps retraining in the background, shut down quiets the link first, and Windows boot loads a different driver over the same path.

Shut down is the only transition verified clean. The others still exercise the marginal link.

## 5. The evidence at a glance

![Six evidence cards and a proves-versus-cannot-prove split](diagrams/09-evidence-summary.png)

A one-screen summary of [EVIDENCE.md](EVIDENCE.md). Six numbers carry the case: 95 floods among 107 recorded resets, 22,333 AER reports on the GPU link, zero errors on the other devices, errors at idle, a clean halt marker, and a clean NTFS volume.

The bottom split is the honest boundary: the logs prove the fault is on the GPU PCIe link, and they cannot say which physical part is marginal.

## 6. How to check it yourself

![Five check steps from collection to transition verdict](diagrams/10-check-flow.png)

The short version of [HOW-TO-CHECK.md](HOW-TO-CHECK.md). Collect the logs, read the reset marker, search for `BadTLP` and `RxErr`, compare the GPU against the other devices, then judge the halt and restart transitions.

Every command in the guide is read-only. The image is a map, not a replacement for the commands and result tables.

## 7. The remaining tests, in order

![Six steps from backup to ASUS service](diagrams/11-fix-path.png)

The short version of [HOW-TO-FIX.md](HOW-TO-FIX.md) from Phase 7 onward. Back up first, then work through the reversible tests: EC reset, Windows Safe Mode, a one-off NVIDIA blacklist boot, and keeping the GPU out of D3cold. If none of them stabilize the machine, the next step is board-level service.

Phases 0 to 6 in the guide cover the driver, ASPM, and halt work, and the image assumes that work is done.

## 8. Timeline

![Six checkpoints from 2026-12-11](diagrams/12-timeline.png)

The repair day in six checkpoints. The fix was applied at 05:53, the halt at 15:57 was clean, the verifier passed at 16:02, the warm reboot at 16:06 flooded, the link errored at idle at 16:20, and the current boot was still running at 18:20.

The table in [TIMELINE.md](TIMELINE.md) has the exact times, boot IDs, and commands behind each point.

## 9. Shut down test before restart

![Halt gate followed by poweroff gate](diagrams/13-shutdown-test.png)

The short version of [POST-REBOOT-CHECK.md](POST-REBOOT-CHECK.md). Run the halt gate first. If the next boot reports `0x00300800`, continue to the poweroff gate. If either gate reports `0x08000800`, stop and treat the path as a hardware fault.

A cold boot can clear the marker. Judge the transition, not uptime.

## Rendering

The images are generated with Python and Pillow from the numbers and timestamps documented in [EVIDENCE.md](EVIDENCE.md). They contain no device serials, disk UUIDs, MAC addresses, or hostnames. The scripts that render them are kept with the case files and are not part of this repository, because they are presentation code, not diagnostic code.

## Related documents

- [WHY.md](WHY.md): the full written explanation of the mechanism.
- [EVIDENCE.md](EVIDENCE.md): the raw counts behind the diagrams.
- [HOW-TO-CHECK.md](HOW-TO-CHECK.md): the commands and result tables.
- [HOW-TO-FIX.md](HOW-TO-FIX.md): the full repair procedure.
- [TIMELINE.md](TIMELINE.md): the chronological record.
- [POST-REBOOT-CHECK.md](POST-REBOOT-CHECK.md): the halt and poweroff gates.
- [PROOF.md](PROOF.md): the terminal cards rendered from real command output.
