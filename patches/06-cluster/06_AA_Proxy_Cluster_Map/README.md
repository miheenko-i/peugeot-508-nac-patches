# 06 — AA Proxy Cluster Map

The phone's navigation on the instrument cluster. Installation and removal are described in the [main README](../README.md).

## On the cluster

**Full view.** The phone's map across the cluster. The next maneuver, the lanes and the arrival time are on the cluster's own navigation widget on the right:

<img src="images/full-view.webp" width="100%" alt="Full view: the phone's map across the cluster, the maneuver on the right">

**Personal view.** The map in the window of the right dial, with the maneuver above it; the music on the left:

<img src="images/personal-view.webp" width="100%" alt="Personal view: the map in the right dial, the music on the left">

**Driving view.** The map in the right dial next to the driving assistance picture:

<img src="images/driving-view.webp" width="100%" alt="Driving view: the map in the right dial next to the car">

All three photos: Android Auto with Google Maps.

## What it does

- **Android Auto and CarPlay.** The map from the phone appears on the instrument cluster with both Android Auto and CarPlay.
- **Factory maneuver cards with Android Auto.** Next to the map, the cluster shows the factory turn-by-turn cards for the next maneuver.
- **Cluster type.** During installation the feature asks which instrument cluster the car has: CIROCCO or Visteon. This choice sets how the picture fits the cluster. Visteon has not been tried in a car yet.

## Bases: ready-made looks of the picture

A base is a ready-made settings file that sets how the map is laid out on the cluster. The bases are in the folder `bases/`:

| Base | Look on the cluster |
|---|---|
| `base-cirocco` (the default) | for the CIROCCO cluster; maneuvers on the cluster's own navigation widget, the apps' own maneuver cards stay out of the picture |
| `base-visteon` | the same for a Visteon cluster: the picture takes all 480 rows (not tried in a car yet) |
| `base1` | the apps' maneuver card at the top in the middle, under the cluster's "brow" |
| `base2` | Waze: both cards on the right, one above the other, the car marker in the middle |
| `base3` | Google Maps: a big card on the right, the car marker on the left; Waze: the maneuver card at the top, the arrival card at the bottom |

**To change the base,** run the installer again with the base's name (the file name without `.config`):
```
sh 06_AA_Proxy_Cluster_Map/install.sh base=base3
```
`base=cirocco` and `base=visteon` work too. Then reboot the NAC with the phone unplugged. If the installed settings were edited by hand, the installer keeps them next to the new ones as `config.before-base`.

## Your own layout

The settings live on the NAC in `/opt/nac-unchained/features/06-aa-cluster-map/config`. The main line is `PICTURE`: it tells the phone where on the cluster it must not put its cards and how large to draw everything.

- `inset_top`, `inset_bottom`, `inset_left`, `inset_right` — margins the apps keep their cards and the car marker out of (the cluster's brow, the dials).
- `density` — the size of everything the app draws: a larger number means larger text and icons and less map.
- `theme` — `0` as the phone decides, `1` light, `2` dark.

Two examples:

```
# Wide map, cards at the sides (base3):
PICTURE="height_margin=124 inset_top=50 inset_bottom=0 inset_left=0 inset_right=0 density=150 theme=2"

# Narrow middle part between the dials, larger look (base-cirocco):
PICTURE="inset_top=0 inset_bottom=8 inset_left=162 inset_right=162 density=130 theme=2"
```

Each base also has its own `SRC_FULL` line: the part of the phone's picture shown on the cluster. Change it together with `PICTURE`. The easiest way is to start from the base file closest to what you want.

The apps choose their layout by the width left between the side margins. Google Maps moves its big card to the right when the map is wide enough. Waze puts both cards on the right only on a very wide map.

After a change to `PICTURE`, unplug the phone and plug it in again: the phone reads the line at the start of a session. After a change to any other line, run the command below and reboot the NAC with the phone unplugged:
```
sh /opt/nac-unchained/features/06-aa-cluster-map/feature-apply.sh
```
A line with an unknown word or a number out of range is refused as a whole, and the phone then draws its full picture.

06 replaces the older [04 — Cluster Nav From Phone](../04_Cluster_Nav_From_Phone). The two are never installed together.
