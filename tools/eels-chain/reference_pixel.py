#!/usr/bin/env python3
"""The numbers EELSAlignmentTests holds for the reference pixel and the signal range of the zero-loss alignment, from exSpy itself.

    pip install exspy==0.3.2 hyperspy==2.4.0
    python tools/eels-chain/reference_pixel.py

Prints, for each case of the tests, exSpy's total shift of every pixel in eV (nan where masked), the offset of the aligned axis and its number of
channels. Six decimals are enough: the shifts come in steps of a sixth of a channel, 1/12 eV.
"""
import numpy as np
import exspy
import hyperspy.api as hs

PLANTED = [0, 0, 0.5, 1, 0, 0.25, -0.5, 2, 0, 1.5, -1, 0]   # channels


def planted_map(empty_first=False, offset=-5.0):
    """4 x 3 pixels, 40 channels of 0.5 eV, a zero-loss peak on channel 10 plus PLANTED, nothing in pixel 0 when `empty_first`."""
    x = np.arange(40.0)
    counts = np.array([1000 * np.exp(-((x - 10 - p) / 1.5) ** 2) + 1 for p in PLANTED])
    if empty_first:
        counts[0] = 0
    s = exspy.signals.EELSSpectrum(counts.reshape(3, 4, 40).copy())
    s.axes_manager[-1].scale, s.axes_manager[-1].offset, s.axes_manager[-1].units = 0.5, offset, "eV"
    return s


def align(name, masked=(), reference=None, empty_first=False, offset=-5.0, **options):
    s = planted_map(empty_first, offset)
    mask = np.zeros((3, 4), bool)
    mask.flat[list(masked)] = True
    # exSpy hands `reference_indices` on to align1D as (x, y). The shifts are read off an image that carries its own energy in every channel.
    if reference is not None:
        options["reference_indices"] = (reference % 4, reference // 4)
    total = np.zeros((3, 4))
    original = type(s).shift1D

    def shift1D(self, shift_array, *args, **kwargs):
        if self is s:
            total[...] += np.asarray(getattr(shift_array, "data", shift_array)).reshape(3, 4)
        return original(self, shift_array, *args, **kwargs)

    type(s).shift1D = shift1D
    try:
        s.align_zero_loss_peak(print_stats=False, show_progressbar=False, mask=hs.signals.BaseSignal(mask).T if masked else None, **options)
    finally:
        type(s).shift1D = original
    axis = s.axes_manager[-1]
    print(name, "| shifts", [round(float(v), 6) for v in total.ravel()], "| offset", round(float(axis.offset), 6), "| channels", axis.size)


for calibrate in (True, False):
    align(f"pixel 0 empty and masked, reference 1, calibrate {calibrate}", masked=[0], reference=1, empty_first=True, calibrate=calibrate, crop=False)
align("exSpy's default there, the fault", masked=[0], empty_first=True, crop=False)
align("default reference", crop=False)
align("reference 2", reference=2, crop=False)
align("nothing in pixel 0, reference 1", reference=1, empty_first=True, crop=False)
align("reference 5, cropped", reference=5)
align("pixels 2 and 7 masked, reference 7", masked=[2, 7], reference=7, crop=False)
align("peak at -8 eV, signal range -12 to -4 eV", offset=-13.0, signal_range=(-12.0, -4.0), crop=False)
align("the same without calibrate", offset=-13.0, signal_range=(-12.0, -4.0), crop=False, calibrate=False)
