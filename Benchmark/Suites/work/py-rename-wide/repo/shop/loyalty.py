"""Loyalty points: one point per whole euro spent."""

from .pricing import calc_total


def points_for(lines, discount=0):
    return calc_total(lines, discount) // 100
