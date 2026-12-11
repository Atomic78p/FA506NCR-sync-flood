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

## 2. The fault chain

![GPU link errors split into correctable and uncorrectable paths](diagrams/07-fault-chain.png)

The detailed view. The RTX 3050 at `01:00.0` sends data over the x8 link to root port `00:01.1`. Correctable errors are retried and logged; the machine continues. An uncorrectable error reaches the data fabric, which issues a sync flood. The evidence strip along the bottom carries the counts from the retained logs.

## 3. Halt versus warm reboot

![Two timelines: clean halt, flooded warm reboot](diagrams/08-halt-vs-reboot.png)

The controlled comparison. Both transitions ran on the same driver and the same cmdline. The halt quiesced the link and powered it down, and the next boot reported the clean ACPI marker `0x00300800`. The warm reboot reset the fabric while the GPU was still powered on the link, the link logged 9 `BadTLP` and 1 `RxErr`, and the next boot reported `0x08000800`.

The difference is the transition, not the operating system. It is also why the ASPM change fixed the halt path but not boot or warm reboot.

## Rendering

The images are generated with Python and Pillow from the numbers and timestamps documented in [EVIDENCE.md](EVIDENCE.md). They contain no device serials, disk UUIDs, MAC addresses, or hostnames. The scripts that render them are kept with the case files and are not part of this repository, because they are presentation code, not diagnostic code.

## Related documents

- [WHY.md](WHY.md): the full written explanation of the mechanism.
- [PROOF.md](PROOF.md): the terminal cards rendered from real command output.
- [EVIDENCE.md](EVIDENCE.md): the raw counts behind the diagrams.
