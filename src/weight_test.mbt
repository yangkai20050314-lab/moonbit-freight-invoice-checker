///|
test "T1 light volumetric cargo: 40x30x50 cm actual 5 kg => vol 12 kg, chargeable 12 kg" {
  let rule = @freight_invoice_checker.default_cm_kg_rule()
  let parcel_a : @freight_invoice_checker.ParcelInput = {
    source_row: 2,
    shipment_id: "SHP-T1",
    parcel_id: "A",
    length_centi: Some(4000L),
    width_centi: Some(3000L),
    height_centi: Some(5000L),
    actual_mg: Some(5_000_000L),
    length_unit_raw: "cm",
    weight_unit_raw: "kg",
  }
  match @freight_invoice_checker.evaluate_piece_weight(rule, parcel_a) {
    Ok(res) => {
      assert_eq(res.volumetric_mg_floor, 12_000_000L)
      assert_eq(res.volumetric_rem, 0L)
      assert_eq(res.basis, @freight_invoice_checker.Volumetric)
      // Must stay exactly 12 kg and never round up to 12.5 kg
      assert_eq(res.chargeable_mg, 12_000_000L)
      assert_eq(
        @freight_invoice_checker.format_mg_as_kg(res.chargeable_mg),
        "12",
      )
    }
    Err(errs) => fail("Unexpected errors: " + errs.length().to_string())
  }
}

///|
test "T2 heavy dense cargo: 20x20x20 cm actual 8.01 kg => vol 1.6 kg, chargeable 8.5 kg" {
  let rule = @freight_invoice_checker.default_cm_kg_rule()
  let parcel_b : @freight_invoice_checker.ParcelInput = {
    source_row: 3,
    shipment_id: "SHP-T2",
    parcel_id: "B",
    length_centi: Some(2000L),
    width_centi: Some(2000L),
    height_centi: Some(2000L),
    actual_mg: Some(8_010_000L),
    length_unit_raw: "CM",
    weight_unit_raw: "KG",
  }
  match @freight_invoice_checker.evaluate_piece_weight(rule, parcel_b) {
    Ok(res) => {
      assert_eq(res.volumetric_mg_floor, 1_600_000L)
      assert_eq(res.volumetric_rem, 0L)
      assert_eq(
        @freight_invoice_checker.format_mg_as_kg(res.volumetric_mg_floor),
        "1.6",
      )
      assert_eq(res.basis, @freight_invoice_checker.Actual)
      assert_eq(res.chargeable_mg, 8_500_000L)
      assert_eq(
        @freight_invoice_checker.format_mg_as_kg(res.chargeable_mg),
        "8.5",
      )
    }
    Err(errs) => fail("Unexpected errors: " + errs.length().to_string())
  }
}

///|
test "T3 multi-piece shipment: A+B sums per-piece to 20.5 kg (not consolidated 14 kg) across swapped order" {
  let rule = @freight_invoice_checker.default_cm_kg_rule()
  let parcel_a : @freight_invoice_checker.ParcelInput = {
    source_row: 2,
    shipment_id: "001",
    parcel_id: "A",
    length_centi: Some(4000L),
    width_centi: Some(3000L),
    height_centi: Some(5000L),
    actual_mg: Some(5_000_000L),
    length_unit_raw: "cm",
    weight_unit_raw: "kg",
  }
  let parcel_b : @freight_invoice_checker.ParcelInput = {
    source_row: 3,
    shipment_id: "001",
    parcel_id: "B",
    length_centi: Some(2000L),
    width_centi: Some(2000L),
    height_centi: Some(2000L),
    actual_mg: Some(8_010_000L),
    length_unit_raw: "cm",
    weight_unit_raw: "kg",
  }
  let fwd = @freight_invoice_checker.audit_shipments(rule, [parcel_a, parcel_b])
  let rev = @freight_invoice_checker.audit_shipments(rule, [parcel_b, parcel_a])
  assert_eq(fwd.length(), 1)
  assert_eq(rev.length(), 1)
  let r = fwd[0]
  assert_eq(r.shipment_id, "001")
  assert_eq(r.status, @freight_invoice_checker.Matched)
  assert_eq(r.pieces.length(), 2)
  assert_eq(r.pieces[0].chargeable_mg, 12_000_000L)
  assert_eq(r.pieces[1].chargeable_mg, 8_500_000L)
  // Authoritative per-piece sum = 20.5 kg
  assert_eq(r.chargeable_mg, Some(20_500_000L))
  assert_eq(r.per_piece_total_mg, Some(20_500_000L))
  // Consolidated reference = ceil(max(13.01, 13.6), 0.5) = 14 kg (kept only for comparison)
  assert_eq(r.consolidated_actual_mg, Some(13_010_000L))
  assert_eq(r.consolidated_volumetric_mg_floor, Some(13_600_000L))
  assert_eq(r.consolidated_chargeable_mg, Some(14_000_000L))
  assert_eq(r.consolidation_gap_mg, Some(6_500_000L))
  // Order swap produces identical weight audit verdict
  assert_eq(rev[0].chargeable_mg, r.chargeable_mg)
  assert_eq(rev[0].per_piece_total_mg, r.per_piece_total_mg)
  assert_eq(rev[0].consolidated_chargeable_mg, r.consolidated_chargeable_mg)
}

///|
test "T7 parcel validation: missing length, missing unit, zero divisor, and negative divisor all block" {
  let rule = @freight_invoice_checker.default_cm_kg_rule()
  let missing_len : @freight_invoice_checker.ParcelInput = {
    source_row: 10,
    shipment_id: "SHP-MISS-LEN",
    parcel_id: "A",
    length_centi: None,
    width_centi: Some(3000L),
    height_centi: Some(5000L),
    actual_mg: Some(5_000_000L),
    length_unit_raw: "cm",
    weight_unit_raw: "kg",
  }
  let missing_unit : @freight_invoice_checker.ParcelInput = {
    source_row: 11,
    shipment_id: "SHP-MISS-UNIT",
    parcel_id: "A",
    length_centi: Some(4000L),
    width_centi: Some(3000L),
    height_centi: Some(5000L),
    actual_mg: Some(5_000_000L),
    length_unit_raw: "",
    weight_unit_raw: "kg",
  }
  let reports = @freight_invoice_checker.audit_shipments(rule, [
    missing_len, missing_unit,
  ])
  assert_eq(reports.length(), 2)
  assert_eq(reports[0].shipment_id, "SHP-MISS-LEN")
  assert_eq(reports[0].status, @freight_invoice_checker.Blocked)
  assert_eq(reports[0].chargeable_mg, None)
  assert_eq(
    reports[0].issues[0].code,
    @freight_invoice_checker.MissingDimension,
  )

  assert_eq(reports[1].shipment_id, "SHP-MISS-UNIT")
  assert_eq(reports[1].status, @freight_invoice_checker.Blocked)
  assert_eq(reports[1].chargeable_mg, None)
  assert_eq(reports[1].issues[0].code, @freight_invoice_checker.MissingUnit)

  let valid_a : @freight_invoice_checker.ParcelInput = {
    source_row: 12,
    shipment_id: "SHP-DIV",
    parcel_id: "A",
    length_centi: Some(4000L),
    width_centi: Some(3000L),
    height_centi: Some(5000L),
    actual_mg: Some(5_000_000L),
    length_unit_raw: "cm",
    weight_unit_raw: "kg",
  }
  let zero_div_rule : @freight_invoice_checker.TariffRule = {
    length_unit: @freight_invoice_checker.Cm,
    weight_unit: @freight_invoice_checker.Kg,
    volumetric_divisor: 0L,
    rounding_step_mg: 500_000L,
    per_piece_mode: true,
  }
  let neg_div_rule : @freight_invoice_checker.TariffRule = {
    length_unit: @freight_invoice_checker.Cm,
    weight_unit: @freight_invoice_checker.Kg,
    volumetric_divisor: -5000L,
    rounding_step_mg: 500_000L,
    per_piece_mode: true,
  }
  let r_zero = @freight_invoice_checker.audit_shipments(zero_div_rule, [valid_a])
  assert_eq(r_zero[0].status, @freight_invoice_checker.Blocked)
  assert_eq(r_zero[0].chargeable_mg, None)
  assert_eq(r_zero[0].issues[0].code, @freight_invoice_checker.InvalidDivisor)

  let r_neg = @freight_invoice_checker.audit_shipments(neg_div_rule, [valid_a])
  assert_eq(r_neg[0].status, @freight_invoice_checker.Blocked)
  assert_eq(r_neg[0].chargeable_mg, None)
  assert_eq(r_neg[0].issues[0].code, @freight_invoice_checker.InvalidDivisor)
}

///|
test "non-terminating volumetric divisor rounds up cleanly without float drift" {
  let rule : @freight_invoice_checker.TariffRule = {
    length_unit: @freight_invoice_checker.Cm,
    weight_unit: @freight_invoice_checker.Kg,
    volumetric_divisor: 6000L,
    rounding_step_mg: 500_000L,
    per_piece_mode: true,
  }
  let p : @freight_invoice_checker.ParcelInput = {
    source_row: 20,
    shipment_id: "SHP-FRAC",
    parcel_id: "F1",
    length_centi: Some(1000L),
    width_centi: Some(1000L),
    height_centi: Some(3001L),
    actual_mg: Some(200_000L),
    length_unit_raw: "cm",
    weight_unit_raw: "kg",
  }
  match @freight_invoice_checker.evaluate_piece_weight(rule, p) {
    Ok(res) => {
      assert_eq(res.volumetric_mg_floor, 500_166L)
      assert_eq(res.volumetric_rem, 4000L)
      assert_eq(res.chargeable_mg, 1_000_000L)
      assert_eq(
        @freight_invoice_checker.format_mg_as_kg(res.chargeable_mg),
        "1",
      )
    }
    Err(errs) => fail("Unexpected errors: " + errs.length().to_string())
  }
}
