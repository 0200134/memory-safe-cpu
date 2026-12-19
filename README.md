# Memory-safe CPU research prototype

This repository contains an **experimental VHDL simulation**, not a complete
x86-64 CPU or a production or safety-certified design. It must not be used to
control real equipment. No ASIC, FPGA, operating system, hypervisor or SCADA
integration is provided.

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
