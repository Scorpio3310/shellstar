"""Loyalty points: one point per whole euro spent."""

from . import pricing


def points_for(lines, discount=0):
    return pricing.compute_total(lines, discount) // 100
