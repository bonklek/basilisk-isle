"""fixture for bin/dress selftest — all names synthetic."""
from samplepkg import AutoCodeword1Engine, plain_helper

NOTE = "keep codeword1 out of the reports"


def tune(cfg_path):
    guard = plain_helper(cfg_path)
    eng = AutoCodeword1Engine(Codeword1Batch_size=8)
    return eng.score(guard)
