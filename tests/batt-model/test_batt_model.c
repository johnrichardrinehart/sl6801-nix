/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Host ASan/UBSan unit tests for the SL6801 adaptive battery Wh/ETA model. */
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "yp3_batt_model.h"

/* Simulated linear voltage across the YP3 discharge grid for test runs */
static const uint16_t test_grid[11] = {
    3350, 3551, 3690, 3791, 3834, 3860, 3890, 3976, 4006, 4021, 4075
};

static uint16_t soc_to_mv(double soc_pct)
{
    if (soc_pct <= 0.0) return test_grid[0];
    if (soc_pct >= 100.0) return test_grid[10];
    double scaled = soc_pct / 10.0;
    int idx = (int)scaled;
    if (idx >= 10) return test_grid[10];
    double frac = scaled - (double)idx;
    return (uint16_t)(test_grid[idx] + frac * (test_grid[idx + 1] - test_grid[idx]) + 0.5);
}

static void test_prior_and_bounds(void)
{
    struct yp3_batt_model m;
    batt_model_init(&m);

    assert(batt_model_total_mwh(&m) == 1110u);
    assert(batt_model_remaining_mwh(&m, 4075u) == 1110u);
    assert(batt_model_remaining_mwh(&m, 3350u) == 0u);
    assert(batt_model_remaining_mwh(&m, 3860u) == 555u); /* 50% grid point */

    int eta_full_base = batt_model_eta_minutes(&m, 4075u, BATT_MODE_BASE);
    int eta_full_bt   = batt_model_eta_minutes(&m, 4075u, BATT_MODE_BT);
    int eta_full_btbl = batt_model_eta_minutes(&m, 4075u, BATT_MODE_BT_BL);
    /* ~19.1 h at 58 mW base, significantly shorter with BT and BT+backlight */
    assert(eta_full_base >= 1130 && eta_full_base <= 1165);
    assert(eta_full_bt < eta_full_base);
    assert(eta_full_btbl < eta_full_bt);
    assert(batt_model_eta_minutes(&m, 3350u, BATT_MODE_BASE) == 0);
    assert(batt_model_eta_minutes(&m, 1000u, BATT_MODE_BASE) == -1);
}

static void test_adaptive_capacity_learning(void)
{
    /* Simulate an aged battery with 60% of nominal capacity (~666 mWh, ~11.5 h
     * at 58 mW base playback). Run 5 discharge passes and verify bins converge. */
    struct yp3_batt_model m;
    batt_model_init(&m);
    const double true_full_s = 11.5 * 3600.0;

    for (int cycle = 0; cycle < 6; cycle++) {
        /* Unplug settle */
        batt_model_sample(&m, soc_to_mv(100.0), 10u, BATT_MODE_BASE, true, true);
        for (int s = 0; s < 4; s++)
            batt_model_sample(&m, soc_to_mv(100.0), 10u, BATT_MODE_BASE, false, false);

        /* Discharge 100% -> 10% in 10 s steps */
        for (int t = 10; t <= (int)(true_full_s * 0.90); t += 10) {
            double soc = 100.0 * (1.0 - (double)t / true_full_s);
            batt_model_sample(&m, soc_to_mv(soc), 10u, BATT_MODE_BASE, false, false);
        }
    }

    uint32_t learned_mwh = batt_model_total_mwh(&m);
    assert(m.dirty);
    /* Must converge well below 1110 mWh prior, close to ~666-760 mWh */
    assert(learned_mwh < 820u && learned_mwh > 580u);

    int eta_50 = batt_model_eta_minutes(&m, soc_to_mv(50.0), BATT_MODE_BASE);
    /* True 50% ETA = 5.75 h = 345 min; expect within ~15% */
    assert(eta_50 >= 290 && eta_50 <= 410);
}

static void test_adaptive_mode_power_learning(void)
{
    /* Battery matches nominal 1110 mWh, but BT draws 160 mW (much higher than
     * the 96 mW prior). Verify mode_mw[BATT_MODE_BT] adapts upward. */
    struct yp3_batt_model m;
    batt_model_init(&m);
    const double bt_full_s = (1110.0 / 160.0) * 3600.0; /* ~6.94 h */

    for (int cycle = 0; cycle < 3; cycle++) {
        batt_model_sample(&m, soc_to_mv(95.0), 10u, BATT_MODE_BT, true, true);
        for (int s = 0; s < 4; s++)
            batt_model_sample(&m, soc_to_mv(95.0), 10u, BATT_MODE_BT, false, false);

        for (int t = 10; t <= (int)(bt_full_s * 0.70); t += 10) {
            double soc = 95.0 - 100.0 * ((double)t / bt_full_s);
            batt_model_sample(&m, soc_to_mv(soc), 10u, BATT_MODE_BT, false, false);
        }
    }

    assert(m.mode_obs[BATT_MODE_BT] >= 6u);
    assert(m.mode_mw[BATT_MODE_BT] >= 135u && m.mode_mw[BATT_MODE_BT] <= 185u);
    /* Reference gauge must remain anchored */
    assert(m.mode_mw[BATT_MODE_BASE] == 58u);
}

static void test_unplug_settle_and_charge_reset(void)
{
    struct yp3_batt_model m;
    batt_model_init(&m);

    /* Plugged in at 4200 mV, then unplugged with rapid surface-charge drop during
     * the first 30 s: must NOT corrupt bin_mws[9]. */
    batt_model_sample(&m, 4200u, 10u, BATT_MODE_BASE, true, true);
    batt_model_sample(&m, 4120u, 10u, BATT_MODE_BASE, false, false);
    batt_model_sample(&m, 4050u, 10u, BATT_MODE_BASE, false, false);
    batt_model_sample(&m, 4010u, 10u, BATT_MODE_BASE, false, false);
    assert(!m.dirty);
    assert(m.bin_mws[9] == 399600u);
}

static void test_serialization_and_crc(void)
{
    struct yp3_batt_model m, loaded;
    batt_model_init(&m);
    m.bin_mws[3] = 312345u;
    m.mode_mw[BATT_MODE_BT] = 142u;
    m.bin_obs[3] = 7u;
    m.mode_obs[BATT_MODE_BT] = 5u;
    m.total_discharge_s = 123456u;

    uint8_t buf[BATT_MODEL_SERIAL_BYTES];
    size_t n = batt_model_serialize(&m, buf);
    assert(n == BATT_MODEL_SERIAL_BYTES);

    assert(batt_model_deserialize(&loaded, buf, n));
    assert(loaded.bin_mws[3] == 312345u);
    assert(loaded.mode_mw[BATT_MODE_BT] == 142u);
    assert(loaded.bin_obs[3] == 7u);
    assert(loaded.mode_obs[BATT_MODE_BT] == 5u);
    assert(loaded.total_discharge_s == 123456u);

    /* Flip one bit -> CRC must reject */
    buf[20] ^= 0x01u;
    assert(!batt_model_deserialize(&loaded, buf, n));
    buf[20] ^= 0x01u;

    /* Truncated buffer -> reject */
    assert(!batt_model_deserialize(&loaded, buf, n - 1u));
}

static void test_formatting(void)
{
    char buf[16];

    batt_model_format_eta(860, 85, buf, sizeof(buf));
    assert(strcmp(buf, "14h20m") == 0);

    batt_model_format_eta(185, 40, buf, sizeof(buf));
    assert(strcmp(buf, "3h5m") == 0);

    batt_model_format_eta(120, 25, buf, sizeof(buf));
    assert(strcmp(buf, "2h") == 0);

    /* Must omit hours when < 60 min (never "0h29m") */
    batt_model_format_eta(29, 10, buf, sizeof(buf));
    assert(strcmp(buf, "29m") == 0);

    batt_model_format_eta(0, 0, buf, sizeof(buf));
    assert(strcmp(buf, "0m") == 0);

    batt_model_format_eta(-1, 72, buf, sizeof(buf));
    assert(strcmp(buf, "72%") == 0);

    /* Full badge strings: B<percentage|[NNhKm]>[+] */
    batt_model_format_badge(860, 85, false, false, buf, sizeof(buf));
    assert(strcmp(buf, "B14h20m") == 0);

    batt_model_format_badge(29, 10, false, false, buf, sizeof(buf));
    assert(strcmp(buf, "B29m") == 0);

    batt_model_format_badge(860, 85, true, true, buf, sizeof(buf));
    assert(strcmp(buf, "B85%+") == 0);

    batt_model_format_badge(860, 80, false, true, buf, sizeof(buf));
    assert(strcmp(buf, "B80%") == 0);

    batt_model_format_badge(-1, 64, false, false, buf, sizeof(buf));
    assert(strcmp(buf, "B64%") == 0);
}

int main(void)
{
    test_prior_and_bounds();
    test_adaptive_capacity_learning();
    test_adaptive_mode_power_learning();
    test_unplug_settle_and_charge_reset();
    test_serialization_and_crc();
    test_formatting();
    printf("ALL BATT-MODEL TESTS PASSED\n");
    return 0;
}
