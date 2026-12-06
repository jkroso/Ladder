// Parametric rounded electronics enclosure with optional lid, vent slots,
// and corner mounting holes. Designed for clean 3D printing without supports.

/* [Box Dimensions] */
// Outer width along X (mm)
box_width = 90; // [20:1:200]
// Outer depth along Y (mm)
box_depth = 60; // [20:1:200]
// Outer height along Z (mm)
box_height = 35; // [12:1:150]
// Shell wall thickness (mm)
wall_thickness = 2.4; // [0.8:0.2:5]
// Outer vertical corner radius (mm)
corner_radius = 6; // [1:0.5:20]

/* [Features] */
// Lid closure style
lid_style = 1; // [0:Open, 1:Snap Lid, 2:Screw Lid]
// Add cooling ventilation slots along both long sides
vent_slots = true;
// Corner mounting holes: [diameter_mm, edge_inset_mm, enabled (0/1)]
mount_holes = [3.2, 5, 1];
// Fit clearance for lid lip (mm)
lid_clearance = 0.25; // [0.1:0.05:0.8]

/* [Detail] */
// Curve facet count
$fn = 48; // [16:4:128]
// Show lid offset beside the base for printing
layout_flat = false;

/* [Hidden] */
eps = 0.05;
r_outer = min(corner_radius, min(box_width, box_depth) / 2 - 1);
r_inner = max(0.8, r_outer - wall_thickness);
inner_w = box_width - 2 * wall_thickness;
inner_d = box_depth - 2 * wall_thickness;
inner_h = box_height - wall_thickness;
hole_dia = mount_holes[0];
hole_inset = max(wall_thickness + hole_dia, mount_holes[1]);
has_mounts = mount_holes[2] > 0.5;
lid_thickness = max(wall_thickness, 2.0);
lip_height = 3.2;

echo(str("Enclosure outer: ", box_width, " x ", box_depth, " x ", box_height, " mm"));
echo(str("Inner cavity: ", inner_w, " x ", inner_d, " x ", inner_h, " mm, lid_style=", lid_style));

module rounded_prism(w, d, h, r) {
  rad = max(0.5, min(r, min(w, d) / 2 - 0.1));
  hull() {
    for (x = [rad, w - rad], y = [rad, d - rad])
      translate([x, y, 0])
        cylinder(r = rad, h = h);
  }
}

module corner_positions(w, d, inset) {
  for (x = [inset, w - inset], y = [inset, d - inset])
    translate([x, y, 0])
      children();
}

module enclosure_base() {
  difference() {
    union() {
      // Main outer shell
      difference() {
        rounded_prism(box_width, box_depth, box_height, r_outer);
        translate([wall_thickness, wall_thickness, wall_thickness])
          rounded_prism(inner_w, inner_d, inner_h + eps, r_inner);
      }

      // Corner standoffs / screw bosses
      if (has_mounts || lid_style == 2) {
        boss_r = hole_dia / 2 + wall_thickness;
        boss_h = lid_style == 2 ? box_height - 0.5 : wall_thickness + 6;
        corner_positions(box_width, box_depth, hole_inset)
          cylinder(r = boss_r, h = boss_h);
      }
    }

    // Mounting or lid screw through-holes
    if (has_mounts || lid_style == 2) {
      corner_positions(box_width, box_depth, hole_inset)
        translate([0, 0, -eps])
          cylinder(d = hole_dia, h = box_height + 2 * eps);
    }

    // Side ventilation slots
    if (vent_slots) {
      slot_w = 2.4;
      slot_pitch = 6.0;
      slot_h = max(4, box_height * 0.45);
      slot_z = wall_thickness + (box_height - wall_thickness - slot_h) / 2;
      span = max(0, box_width - 2 * max(r_outer + 6, hole_inset + hole_dia + 4));
      count = max(1, floor(span / slot_pitch));
      start_x = (box_width - (count - 1) * slot_pitch) / 2;
      for (i = [0 : count - 1]) {
        translate([start_x + i * slot_pitch, -eps, slot_z])
          hull() {
            translate([0, 0, slot_w / 2])
              rotate([-90, 0, 0])
                cylinder(d = slot_w, h = box_depth + 2 * eps);
            translate([0, 0, slot_h - slot_w / 2])
              rotate([-90, 0, 0])
                cylinder(d = slot_w, h = box_depth + 2 * eps);
          }
      }
    }
  }
}

module enclosure_lid() {
  lip_w = inner_w - 2 * lid_clearance;
  lip_d = inner_d - 2 * lid_clearance;
  lip_r = max(0.6, r_inner - lid_clearance);
  lip_wall = max(1.2, wall_thickness * 0.65);

  difference() {
    union() {
      // Lid top plate
      rounded_prism(box_width, box_depth, lid_thickness, r_outer);

      // Snap-fit inner registration lip
      if (lid_style == 1 && lip_w > 4 && lip_d > 4) {
        translate([wall_thickness + lid_clearance, wall_thickness + lid_clearance, -lip_height])
          difference() {
            rounded_prism(lip_w, lip_d, lip_height + eps, lip_r);
            translate([lip_wall, lip_wall, -eps])
              rounded_prism(lip_w - 2 * lip_wall, lip_d - 2 * lip_wall, lip_height + 3 * eps, max(0.4, lip_r - lip_wall));
          }
      }
    }

    // Counterbored screw holes for Screw Lid style
    if (lid_style == 2) {
      corner_positions(box_width, box_depth, hole_inset) {
        translate([0, 0, -eps])
          cylinder(d = hole_dia + 0.3, h = lid_thickness + 2 * eps);
        translate([0, 0, lid_thickness - 1.2])
          cylinder(d = hole_dia * 1.9, h = 1.4);
      }
    }
  }
}

// Assemble enclosure with distinct colors for multi-part 3MF preview
color("SteelBlue")
  enclosure_base();

if (lid_style > 0) {
  color("Gold") {
    if (layout_flat) {
      translate([box_width + 12, 0, lid_thickness])
        rotate([0, 180, 0])
          translate([-box_width, 0, 0])
            enclosure_lid();
    } else {
      translate([0, 0, box_height + 6])
        enclosure_lid();
    }
  }
}
