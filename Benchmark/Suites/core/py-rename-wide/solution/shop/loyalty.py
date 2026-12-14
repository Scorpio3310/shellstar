"""Loyalty points: one point per whole euro spent."""

from .pricing import compute_total


def points_for(lines, discount=0):
    return compute_total(lines, discount) // 100
