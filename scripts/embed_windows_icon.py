#!/usr/bin/env python3
"""
Generates a COFF x86_64 (.syso) Windows PE resource object containing RT_ICON,
RT_GROUP_ICON, and optional RT_MANIFEST so `GOOS=windows GOARCH=amd64 go build`
embeds the unified CineInsight app icon directly into `cineinsightd.exe`.
"""
import pathlib
import struct
import sys


def align8(buf: bytearray) -> None:
    rem = len(buf) % 8
    if rem:
        buf.extend(b"\x00" * (8 - rem))


def build_rsrc_syso(ico_path: pathlib.Path, manifest_path: pathlib.Path | None, out_syso: pathlib.Path) -> None:
    ico = ico_path.read_bytes()
    reserved, ico_type, count = struct.unpack_from("<HHH", ico, 0)
    if reserved != 0 or ico_type != 1 or count == 0:
        raise ValueError(f"Invalid ICO header in {ico_path}")

    frames: list[tuple[bytes, bytes]] = []
    grp_entries = bytearray(struct.pack("<HHH", 0, 1, count))
    for i in range(count):
        entry = ico[6 + i * 16 : 6 + (i + 1) * 16]
        w, h, color_cnt, rsv, planes, bit_cnt, size, offset = struct.unpack("<BBBBHHII", entry)
        img_bytes = ico[offset : offset + size]
        icon_id = i + 1
        grp_entries.extend(struct.pack("<BBBBHHIH", w, h, color_cnt, rsv, planes or 1, bit_cnt or 32, size, icon_id))
        frames.append((icon_id, img_bytes))

    # Resource types (sorted ascending by ID per PE spec):
    #   3  = RT_ICON        (IDs 1..count)
    #   14 = RT_GROUP_ICON  (ID 1)
    #   24 = RT_MANIFEST    (ID 1, optional)
    type_items: list[tuple[int, list[tuple[int, bytes]]]] = [
        (3, frames),
        (14, [(1, bytes(grp_entries))]),
    ]
    if manifest_path and manifest_path.is_file():
        type_items.append((24, [(1, manifest_path.read_bytes())]))

    num_types = len(type_items)
    total_leaves = sum(len(items) for _, items in type_items)

    # Calculate deterministic layout inside .rsrc section:
    # Level 1: 1 root directory (16 + 8 * num_types)
    l1_off = 0
    l1_size = 16 + 8 * num_types

    # Level 2: one directory per type
    l2_off = l1_off + l1_size
    l2_offsets: list[int] = []
    cur = l2_off
    for _, items in type_items:
        l2_offsets.append(cur)
        cur += 16 + 8 * len(items)

    # Level 3: one language directory (lang 0x0409) per leaf
    l3_off = cur
    l3_offsets: list[int] = []
    for _ in range(total_leaves):
        l3_offsets.append(cur)
        cur += 16 + 8

    # Data entries: 16 bytes per leaf
    data_entries_off = cur
    cur += 16 * total_leaves

    rsrc = bytearray(cur)

    # Write Level 1 root directory
    struct.pack_into("<IIHHHH", rsrc, l1_off, 0, 0, 0, 0, 0, num_types)
    for t_idx, (type_id, _) in enumerate(type_items):
        struct.pack_into("<II", rsrc, l1_off + 16 + t_idx * 8, type_id, 0x80000000 | l2_offsets[t_idx])

    # Append raw payloads after data entries (8-byte aligned) and fill L2, L3, DataEntry
    reloc_offsets: list[int] = []
    leaf_idx = 0
    for t_idx, (_, items) in enumerate(type_items):
        dir_off = l2_offsets[t_idx]
        struct.pack_into("<IIHHHH", rsrc, dir_off, 0, 0, 0, 0, 0, len(items))
        for i_idx, (res_id, payload) in enumerate(items):
            l3_dir = l3_offsets[leaf_idx]
            struct.pack_into("<II", rsrc, dir_off + 16 + i_idx * 8, res_id, 0x80000000 | l3_dir)

            de_off = data_entries_off + leaf_idx * 16
            struct.pack_into("<IIHHHH", rsrc, l3_dir, 0, 0, 0, 0, 0, 1)
            struct.pack_into("<II", rsrc, l3_dir + 16, 0x0409, de_off)

            align8(rsrc)
            payload_off = len(rsrc)
            rsrc.extend(payload)

            # IMAGE_RESOURCE_DATA_ENTRY: OffsetToData (RVA relocated via ADDR32NB), Size, CodePage, Reserved
            struct.pack_into("<IIII", rsrc, de_off, payload_off, len(payload), 0, 0)
            reloc_offsets.append(de_off)
            leaf_idx += 1

    align8(rsrc)

    # COFF file layout:
    # [0..20)   IMAGE_FILE_HEADER (AMD64 = 0x8664)
    # [20..60)  IMAGE_SECTION_HEADER (.rsrc)
    # [60..60+len(rsrc)) .rsrc data
    # Relocations (10 bytes each: VirtualAddress(4), SymbolTableIndex(4), Type(2) = IMAGE_REL_AMD64_ADDR32NB = 3)
    # Symbol table (18 bytes: ".rsrc\0\0\0", Value=0, SectionNumber=1, Type=0, StorageClass=3 STATIC, Aux=0)
    # String table (4 bytes: size=4)
    raw_ptr = 20 + 40
    reloc_ptr = raw_ptr + len(rsrc)
    relocs = bytearray()
    for roff in reloc_offsets:
        relocs.extend(struct.pack("<IIH", roff, 0, 0x0003))

    sym_ptr = reloc_ptr + len(relocs)
    symtab = struct.pack("<8sIhHBB", b".rsrc\x00\x00\x00", 0, 1, 0, 3, 0)
    strtab = struct.pack("<I", 4)

    file_hdr = struct.pack(
        "<HHIIIHH",
        0x8664,          # IMAGE_FILE_MACHINE_AMD64
        1,               # NumberOfSections
        0,               # TimeDateStamp
        sym_ptr,         # PointerToSymbolTable
        1,               # NumberOfSymbols
        0,               # SizeOfOptionalHeader
        0x0004,          # IMAGE_FILE_LINE_NUMS_STRIPPED
    )
    sec_hdr = struct.pack(
        "<8sIIIIIIHHI",
        b".rsrc\x00\x00\x00",
        0,               # VirtualSize
        0,               # VirtualAddress
        len(rsrc),       # SizeOfRawData
        raw_ptr,         # PointerToRawData
        reloc_ptr,       # PointerToRelocations
        0,               # PointerToLinenumbers
        len(reloc_offsets),
        0,
        0x40000040,      # IMAGE_SCN_CNT_INITIALIZED_DATA | IMAGE_SCN_MEM_READ
    )

    out_syso.write_bytes(file_hdr + sec_hdr + rsrc + relocs + symtab + strtab)


if __name__ == "__main__":
    ico_arg = pathlib.Path(sys.argv[1])
    out_arg = pathlib.Path(sys.argv[2])
    manifest_arg = pathlib.Path(sys.argv[3]) if len(sys.argv) > 3 else None
    build_rsrc_syso(ico_arg, manifest_arg, out_arg)
