package com.kikonext.asr;

import org.junit.Test;

import java.util.List;

import static org.junit.Assert.*;

public class CpuTopologyTest {
    @Test public void parsesLinuxCpuListsAndWideHexMasks() {
        assertEquals(List.of(0, 1, 2, 3, 4, 5, 6, 7), CpuTopology.parseCpuList("7, 0-3,4-6,2\n"));
        assertEquals(List.of(), CpuTopology.parseCpuList(""));
        assertThrows(IllegalArgumentException.class, () -> CpuTopology.parseCpuList("3-1"));
        assertEquals(List.of(0, 1, 2, 3), CpuTopology.parseHexMask("0x0f"));
        assertEquals(List.of(0, 1, 2, 3), CpuTopology.parseHexMask("F"));
        assertEquals(List.of(0, 64), CpuTopology.parseHexMask("0x10000000000000001"));
        assertEquals("0x10000000000000001", CpuTopology.toHexMask(List.of(64, 0, 64)));
        assertNull(CpuTopology.toHexMask(List.of()));
        assertThrows(IllegalArgumentException.class, () -> CpuTopology.parseHexMask("0xZZ"));
    }

    @Test public void classifiesHomogeneousAndHeterogeneousCores() {
        var homogeneous = CpuTopology.classifyCores(List.of(core(1, 100, true), core(0, 100, false)));
        assertEquals(List.of("little", "little"), homogeneous.stream().map(CpuTopology.CoreInfo::cluster).toList());
        var dualTier = CpuTopology.classifyCores(List.of(core(2, 300, true), core(0, 100, false)));
        assertEquals(List.of("little", "big"), dualTier.stream().map(CpuTopology.CoreInfo::cluster).toList());
        var fallback = CpuTopology.classifyCores(List.of(new CpuTopology.RawCore(0, 0, 200, true),
                core(1, 400, true), core(2, 500, true), core(3, 900, true)));
        assertEquals(List.of("little", "medium", "medium", "big"),
                fallback.stream().map(CpuTopology.CoreInfo::cluster).toList());
    }

    @Test public void affinityAlwaysIntersectsAllowedCores() {
        var cores = CpuTopology.classifyCores(List.of(core(0, 100, false), core(3, 100, true), core(1, 100, true),
                core(4, 100, true), core(2, 200, true), core(5, 300, false)));
        assertNull(CpuTopology.resolveAffinityMask(cores, "auto", List.of(), null));
        assertEquals("0xa", CpuTopology.resolveAffinityMask(cores, "little_2", List.of(), null));
        assertEquals("0x1a", CpuTopology.resolveAffinityMask(cores, "little_all", List.of(), null));
        assertEquals("0x6", CpuTopology.resolveAffinityMask(cores, "custom_cores", List.of(0, 1, 2, 99), null));
        assertEquals("0x1e", CpuTopology.resolveAffinityMask(cores, "custom_mask", List.of(), "0xff"));
        assertNull(CpuTopology.resolveAffinityMask(cores, "custom_mask", List.of(), "0x21"));
        var snapshot = new CpuTopology.Snapshot(cores, true).toMap();
        assertEquals(List.of(1, 2, 3, 4), snapshot.get("allowedCoreIds"));
        assertEquals("0xa", snapshot.get("little2MaskHex"));
    }

    @Test public void littleTwoFallsBackToLowestAllowedScores() {
        var cores = CpuTopology.classifyCores(List.of(core(0, 100, false), core(7, 100, true), core(4, 400, true),
                core(2, 300, true), core(1, 500, true)));
        assertEquals("0x84", CpuTopology.resolveAffinityMask(cores, "little_2", List.of(), null));
        assertEquals("0x80", CpuTopology.resolveAffinityMask(cores, "little_all", List.of(), null));
    }

    private static CpuTopology.RawCore core(int id, int capacity, boolean allowed) {
        return new CpuTopology.RawCore(id, capacity, capacity * 10, allowed);
    }
}
