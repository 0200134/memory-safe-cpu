# Memory-safe CPU research prototype

This repository contains an **experimental VHDL simulation prototype**, not a
complete x86-64 CPU or a production or safety-certified design. It must not be
used to control real equipment. The AXI4-Lite wrapper and Linux driver are
integration examples; FPGA implementation, timing closure and deployment on a
Linux system have not been validated.

The prototype executes just these 64-bit x86 instruction encodings:

| Encoding | Operation |
| --- | --- |
| `48 B8 imm64` | `mov rax, imm64` |
| `48 BB imm64` | `mov rbx, imm64` |
| `48 89 03` | `mov [rbx], rax` |
| `48 8B 03` | `mov rax, [rbx]` |
| `F4` | halt simulation |

Immediate values and data are little-endian. Instructions come from an
external byte-addressed, combinational ROM; data lives in a separate internal
byte array. All eight bytes of a load or store must fit in the configured data
region and the 64-bit address space. Invalid instructions, truncated
instructions, and invalid data accesses stop execution with `fault` asserted.
Reset clears registers and data memory. The ROM provider must supply the
requested byte without wait states.

This is not a general x86-64 implementation: there are no other instructions,
registers, privilege levels, paging, interrupts, canonical-address checks,
virtualization, bus protocols, timing guarantees or real x86 exception
semantics. A single fixed bounds check is **not** general memory safety and
does not prevent misuse within the region. There is no authentication,
isolation between programs, fault tolerance, or connection to
[new-generation-scada](https://github.com/0200134/new-generation-scada).
That project itself is simulation-only. Independent protective systems remain
necessary for any real control environment.

## Run the simulation

With GNU Make and GHDL installed:

```sh
make test
```

The testbench exercises supported instructions, valid boundary accesses,
out-of-bounds and overflowing addresses, invalid or unknown instruction bytes,
unsupported addressing modes and truncated code.
The source is intended for simulation; ASIC synthesis and implementation have
not been validated.

## AXI4-Lite and Linux platform driver

`rtl/cpu_axi_lite.vhd` wraps the CPU core in a 32-bit AXI4-Lite slave. Its
12-bit byte address space uses this register map:

| Offset | Access | Description |
| --- | --- | --- |
| `0x000` | W | Control: bit 1 resets/stops; bit 0 starts |
| `0x004` | R | Status: bit 0 running, bit 1 halted, bit 2 fault |
| `0x008` | R | Instruction program counter |
| `0x00c`, `0x010` | R | RAX low/high 32 bits |
| `0x014`, `0x018` | R | RBX low/high 32 bits |
| `0x100`–`0x1ff` | R/W | 256-byte instruction memory |

The Linux platform driver in `linux/` binds to the Device Tree compatible
string `0200134,memory-safe-cpu-1.0`. It exposes a write-only `program` binary
attribute, a write-only `run` attribute, and a read-only `status` attribute
under the platform device's sysfs directory. Writing up to 255 bytes to
`program` appends the `F4` halt instruction. Write `1` to `run` to reset and
start the CPU; read `status` to inspect state, PC and registers. Programs can
only be replaced while the CPU is not running.

Build the out-of-tree module against the target system's configured kernel
headers:

```sh
make -C /lib/modules/$(uname -r)/build M="$PWD/linux" modules
```

The device-tree binding example is in
`linux/0200134,memory-safe-cpu.yaml`. The MMIO layout and driver are a starting
point for FPGA integration; the design has no interrupts, and the Linux driver
does not make the prototype a general-purpose processor or a security boundary.

## Experimental Ethernet MAC

`rtl/rmii_mac.vhd` is a standalone 100 Mbps, full-duplex Ethernet framing
prototype with 50 MHz RMII-style two-bit signals and buffered byte-stream
interfaces. The transmitter replaces bytes 6–11 of every accepted frame with
the elaboration-time `SOURCE_MAC`, regardless of the supplied frame's source
address. It generates the preamble, padding, FCS and inter-frame gap. Frames
must be 14–1514 bytes excluding FCS; shorter and longer transmit frames are
rejected. The receiver checks the FCS and provides accepted frames without the
FCS; it accepts all destination addresses and drops frames while its single
receive buffer is occupied. `tx_rejected` and `rx_dropped` are one-cycle pulses.

The default `02:00:00:00:00:01` is **only a simulation example**: assign a
unique locally administered unicast address when building each device. The
MAC has no runtime address register, but its generic can be changed when
building a bitstream. Preventing a privileged user from replacing the FPGA
configuration or bypassing this block requires board-specific authenticated
configuration, debug/boot protections and a trusted, non-bypassable physical
data path; these protections are not implemented here. A fixed source MAC is
not authentication and cannot prevent spoofing by other devices.

This block is **not yet a usable Linux Ethernet device**: it is not connected to
the CPU, AXI-Lite wrapper or Linux driver, and has no MDIO/PHY configuration,
clock/reset or pin constraints, link management, DMA, or interrupts. Receive
logic assumes `rmii_crs_dv` remains asserted continuously for the whole frame;
it does not handle RMII end-of-frame carrier/data-valid toggling. The block
has not been validated against a physical PHY and must not be used for real
networking or security enforcement.
