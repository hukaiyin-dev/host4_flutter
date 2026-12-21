package com.host4.libretro;

import org.junit.Test;

import static org.junit.Assert.*;

public class StateBudgetTest {
    @Test public void exportReservesHeapBeforeCapture() {
        long heap = 128L << 20;
        assertTrue(StateBudget.captureLimit(heap, true) < (32L << 20));
        assertTrue(StateBudget.captureLimit(heap, true) >= (16L << 20));
        assertEquals(64L << 20, StateBudget.captureLimit(heap, false));
        assertEquals(0, StateBudget.captureLimit(0, true));
    }

    @Test public void encodeAccountsForPaddingAndDoesNotOverflow() {
        assertTrue(StateBudget.canEncode(3, 16));
        assertFalse(StateBudget.canEncode(4, 31));
        assertTrue(StateBudget.canEncode(4, 32));
        assertFalse(StateBudget.canEncode(Integer.MAX_VALUE, Integer.MAX_VALUE));
        assertFalse(StateBudget.canEncode(0, 64));
    }
}
