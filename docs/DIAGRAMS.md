# Diagrams

These three images explain the failure in pictures. They are drawn from the same evidence as the rest of the repository, but they are explanatory diagrams, not terminal output. For the captured command output, see [PROOF.md](PROOF.md).

## 1. The simple story

![Four steps from a weak PCIe link to a platform reset](diagrams/00-simple-story.png)

Start here. Four steps explain the whole case:

1. The link between the GPU and the AMD chip is at the edge of its electrical limit.
2. Damaged packets are retried automatically, so the laptop usually keeps running.
3. Sometimes a packet cannot be repaired.
4. The AMD data fabric resets the whole laptop to protect data integrity. The reset code is `0x08000800`.

The bottom strip connects the mechanism to what a user sees: two to five boot attempts, Windows Automatic Repair, and logs that often end before the reset.

## 2. Where the problem is

![Only the GPU link reports errors; SSD, Wi-Fi, and Ethernet are clean](diagrams/07-fault-chain.png)

The fault sits on one link. The GPU and the AMD chip are both healthy enough to report the problem, and every other device reports zero errors. The GPU link produced 22,333 AER reports in the retained logs. The SSD, Wi-Fi, and Ethernet produced none.

That is why a driver update, a Windows reinstall, or a filesystem repair does not help. The failing path is the physical link between the GPU and the AMD chip.

## 3. Shut down versus restart

![A clean shut down compared with a crashing restart](diagrams/08-halt-vs-reboot.png)

Both transitions ran on the same driver and the same cmdline. A shut down quiets the link before power is removed, and the next start reports the clean ACPI marker `0x00300800`. A restart resets the AMD chip while the GPU still holds the link open. The link glitches during that reset, and the next start reports `0x08000800`.

The difference is the transition, not the operating system. It is also why the ASPM change fixed the shut down path but not boot or restart.

## Rendering

The images are generated with Python and Pillow from the numbers and timestamps documented in [EVIDENCE.md](EVIDENCE.md). They contain no device serials, disk UUIDs, MAC addresses, or hostnames. The scripts that render them are kept with the case files and are not part of this repository, because they are presentation code, not diagnostic code.

## Related documents

- [WHY.md](WHY.md): the full written explanation of the mechanism.
- [PROOF.md](PROOF.md): the terminal cards rendered from real command output.
- [EVIDENCE.md](EVIDENCE.md): the raw counts behind the diagrams.
