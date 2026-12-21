package com.host4.libretro;

final class StateBudget {
    private StateBudget() {}

    static long available() {
        Runtime heap = Runtime.getRuntime();
        return heap.maxMemory() - (heap.totalMemory() - heap.freeMemory());
    }

    static long captureLimit(long available, boolean export) {
        // Capture briefly holds native and Java copies. Export later holds the
        // raw bytes plus up to four Base64-sized buffers for the channel.
        if (available <= 0) return 0;
        return export ? available / (3 + 4 * 4) * 3 : available / 2;
    }

    static boolean canEncode(int bytes, long available) {
        long base64Bytes = ((bytes + 2L) / 3) * 4;
        return bytes > 0 && base64Bytes * 4 <= available;
    }
}
