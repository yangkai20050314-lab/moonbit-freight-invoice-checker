///|
fn find_settlement(
  reports : Array[@freight_invoice_checker.InvoiceSettlementReport],
  id : String,
) -> @freight_invoice_checker.InvoiceSettlementReport? {
  for r in reports {
    if r.invoice_id == id {
      return Some(r)
    }
  }
  None
}

///|
fn find_settlement_issue(
  issues : Array[@freight_invoice_checker.AuditIssue],
  code : @freight_invoice_checker.IssueCode,
) -> Bool {
  for i in issues {
    if i.code == code {
      return true
    }
  }
  false
}

///|
test "S1 & S2: 135 USD pair separates CarrierOvercharge (Case A) from DetailSumMismatch (Case B)" {
  let rule = @freight_invoice_checker.default_cm_kg_rule()
  let parcels_csv = "shipment_id,parcel_id,length,width,height,length_unit,actual_weight,weight_unit\n" +
    "SHP-135,P1,40,30,50,cm,5,kg\n"
  // Contract: 12 kg * $10/kg + $15 fixed fuel - $5 rebate = $130 (13000 cents)
  let contracts_csv = "shipment_id,currency,rate_per_unit_cents,fuel_bps,fixed_surcharge_cents,fixed_discount_cents\n" +
    "SHP-135,USD,1000,0,1500,500\n"
  let headers_csv = "invoice_id,shipment_id,currency,stated_total_cents\n" +
    "INV-OVERCHARGE,SHP-135,USD,13500\n" +
    "INV-SUM-MISMATCH,SHP-135,USD,13500\n"
  let charges_csv = "invoice_id,line_key,charge_type,currency,amount_cents\n" +
    "INV-OVERCHARGE,L1,BASE_FREIGHT,USD,12500\n" +
    "INV-OVERCHARGE,L2,FUEL_SURCHARGE,USD,1500\n" +
    "INV-OVERCHARGE,L3,REBATE,USD,-500\n" +
    "INV-SUM-MISMATCH,L1,BASE_FREIGHT,USD,12000\n" +
    "INV-SUM-MISMATCH,L2,FUEL_SURCHARGE,USD,1500\n" +
    "INV-SUM-MISMATCH,L3,REBATE,USD,-500\n"
  let payments_csv = "invoice_id,receipt_id,currency,net_paid_cents,settlement_status\n" +
    "INV-OVERCHARGE,PAY-1,USD,13500,settled\n" +
    "INV-SUM-MISMATCH,PAY-2,USD,13000,settled\n"

  let rep = @freight_invoice_checker.audit_settlements(
    rule,
    @freight_invoice_checker.parse_parcels_csv(parcels_csv),
    @freight_invoice_checker.parse_contract_pricings_csv(contracts_csv),
    @freight_invoice_checker.parse_invoice_headers_csv(headers_csv),
    @freight_invoice_checker.parse_charge_lines_csv(charges_csv),
    @freight_invoice_checker.parse_payment_receipts_csv(payments_csv),
  )
  assert_eq(rep.global_issues.length(), 0)

  // Case A (Carrier Overcharge): A=13000, B=13500, C=13500, P=13500 => C-B=0, P-A=+500
  let s_over = find_settlement(rep.settlements, "INV-OVERCHARGE").unwrap()
  assert_eq(s_over.chargeable_mg, Some(12_000_000L))
  assert_eq(s_over.expected_base_freight_cents, Some(12000L))
  assert_eq(s_over.expected_total_cents, Some(13000L))
  assert_eq(s_over.detail_sum_cents, Some(13500L))
  assert_eq(s_over.stated_total_cents, Some(13500L))
  assert_eq(s_over.settled_paid_cents, Some(13500L))
  assert_eq(s_over.invoice_gap_cents, Some(0L))
  assert_eq(s_over.payment_gap_cents, Some(500L))
  assert_eq(s_over.classification, CarrierOvercharge)

  // Case B (Detail Sum Mismatch): A=13000, B=13000, C=13500, P=13000 => C-B=+500, P-A=0
  let s_sum = find_settlement(rep.settlements, "INV-SUM-MISMATCH").unwrap()
  assert_eq(s_sum.expected_total_cents, Some(13000L))
  assert_eq(s_sum.detail_sum_cents, Some(13000L))
  assert_eq(s_sum.stated_total_cents, Some(13500L))
  assert_eq(s_sum.settled_paid_cents, Some(13000L))
  assert_eq(s_sum.invoice_gap_cents, Some(500L))
  assert_eq(s_sum.payment_gap_cents, Some(0L))
  assert_eq(s_sum.classification, DetailSumMismatch)
}

///|
test "S3: 220 RMB two-piece contract with percentage fuel separates overcharge (+20.50) from sum mismatch (+0.07)" {
  let rule = @freight_invoice_checker.default_cm_kg_rule()
  let parcels_csv = "shipment_id,parcel_id,length,width,height,length_unit,actual_weight,weight_unit\n" +
    "001,A,40,30,50,cm,5,kg\n" +
    "001,B,20,20,20,cm,8.01,kg\n" +
    "1,C,20,20,20,cm,8.01,kg\n"
  // 001: 20.5 kg * 1000 = 20500, +10% fuel (2050) - 550 discount = 22000 cents (220.00 CNY)
  // 1: 8.5 kg * 1000 = 8500, +0% fuel + 500 fixed - 0 discount = 9000 cents (90.00 CNY)
  let contracts_csv = "shipment_id,currency,rate_per_unit_cents,fuel_bps,fixed_surcharge_cents,fixed_discount_cents\n" +
    "001,CNY,1000,1000,0,550\n" +
    "1,CNY,1000,0,500,0\n"
  let headers_csv = "invoice_id,shipment_id,currency,stated_total_cents\n" +
    "001,001,CNY,24050\n" +
    "INV-002,001,CNY,22007\n" +
    "1,1,CNY,9000\n"
  let charges_csv = "invoice_id,line_key,charge_type,currency,amount_cents\n" +
    "001,F01,BASE_FREIGHT,CNY,21000\n" +
    "001,F02,FUEL_SURCHARGE,CNY,2100\n" +
    "001,F03,REMOTE_AREA,CNY,1500\n" +
    "001,F04,REBATE,CNY,-550\n" +
    "INV-002,F01,BASE_FREIGHT,CNY,20500\n" +
    "INV-002,F02,FUEL_SURCHARGE,CNY,2050\n" +
    "INV-002,F03,REBATE,CNY,-550\n" +
    "1,F01,BASE_FREIGHT,CNY,8500\n" +
    "1,F02,FIXED_SURCHARGE,CNY,500\n"
  let payments_csv = "invoice_id,receipt_id,currency,net_paid_cents,settlement_status\n" +
    "001,R1,CNY,24050,settled\n" +
    "INV-002,R2,CNY,22000,settled\n" +
    "1,R3,CNY,9000,settled\n"

  let rep = @freight_invoice_checker.audit_settlements(
    rule,
    @freight_invoice_checker.parse_parcels_csv(parcels_csv),
    @freight_invoice_checker.parse_contract_pricings_csv(contracts_csv),
    @freight_invoice_checker.parse_invoice_headers_csv(headers_csv),
    @freight_invoice_checker.parse_charge_lines_csv(charges_csv),
    @freight_invoice_checker.parse_payment_receipts_csv(payments_csv),
  )

  let s001 = find_settlement(rep.settlements, "001").unwrap()
  assert_eq(s001.chargeable_mg, Some(20_500_000L))
  assert_eq(s001.expected_base_freight_cents, Some(20500L))
  assert_eq(s001.expected_fuel_pct_cents, Some(2050L))
  assert_eq(s001.expected_total_cents, Some(22000L))
  assert_eq(s001.invoice_gap_cents, Some(0L))
  assert_eq(s001.payment_gap_cents, Some(2050L))
  assert_eq(s001.classification, CarrierOvercharge)

  let s002 = find_settlement(rep.settlements, "INV-002").unwrap()
  assert_eq(s002.expected_total_cents, Some(22000L))
  assert_eq(s002.detail_sum_cents, Some(22000L))
  assert_eq(s002.stated_total_cents, Some(22007L))
  assert_eq(s002.settled_paid_cents, Some(22000L))
  assert_eq(s002.invoice_gap_cents, Some(7L))
  assert_eq(s002.payment_gap_cents, Some(0L))
  assert_eq(s002.classification, DetailSumMismatch)

  // Leading-zero isolation: "1" stays completely independent from "001"
  let s1 = find_settlement(rep.settlements, "1").unwrap()
  assert_eq(s1.chargeable_mg, Some(8_500_000L))
  assert_eq(s1.expected_total_cents, Some(9000L))
  assert_eq(s1.invoice_gap_cents, Some(0L))
  assert_eq(s1.payment_gap_cents, Some(0L))
  assert_eq(s1.classification, SettlementMatched)
}

///|
test "S4: missing or pending receipt never classifies as confirmed CarrierOvercharge" {
  let rule = @freight_invoice_checker.default_cm_kg_rule()
  let parcels = @freight_invoice_checker.parse_parcels_csv(
    "shipment_id,parcel_id,length,width,height,length_unit,actual_weight,weight_unit\nSHP-1,P1,40,30,50,cm,5,kg\n",
  )
  let contracts = @freight_invoice_checker.parse_contract_pricings_csv(
    "shipment_id,currency,rate_per_unit_cents,fuel_bps,fixed_surcharge_cents,fixed_discount_cents\nSHP-1,USD,1000,0,1500,500\n",
  )
  let headers = @freight_invoice_checker.parse_invoice_headers_csv(
    "invoice_id,shipment_id,currency,stated_total_cents\n" +
    "INV-NO-RECEIPT,SHP-1,USD,13500\n" +
    "INV-PENDING-ONLY,SHP-1,USD,13500\n" +
    "INV-UNSETTLED-BOTH,SHP-1,USD,13500\n",
  )
  let charges = @freight_invoice_checker.parse_charge_lines_csv(
    "invoice_id,line_key,charge_type,currency,amount_cents\n" +
    "INV-NO-RECEIPT,L1,BASE_FREIGHT,USD,12500\n" +
    "INV-NO-RECEIPT,L2,FUEL,USD,1500\n" +
    "INV-NO-RECEIPT,L3,REBATE,USD,-500\n" +
    "INV-PENDING-ONLY,L1,BASE_FREIGHT,USD,12500\n" +
    "INV-PENDING-ONLY,L2,FUEL,USD,1500\n" +
    "INV-PENDING-ONLY,L3,REBATE,USD,-500\n" +
    "INV-UNSETTLED-BOTH,L1,BASE_FREIGHT,USD,12000\n" +
    "INV-UNSETTLED-BOTH,L2,FUEL,USD,1500\n" +
    "INV-UNSETTLED-BOTH,L3,REBATE,USD,-500\n",
  )
  let receipts = @freight_invoice_checker.parse_payment_receipts_csv(
    "invoice_id,receipt_id,currency,net_paid_cents,settlement_status\n" +
    "INV-PENDING-ONLY,PND-1,USD,13500,pending\n",
  )

  let rep = @freight_invoice_checker.audit_settlements(
    rule, parcels, contracts, headers, charges, receipts,
  )

  let no_rec = find_settlement(rep.settlements, "INV-NO-RECEIPT").unwrap()
  assert_eq(no_rec.classification, UnsettledOverbill)
  assert_eq(no_rec.settled_paid_cents, None)
  assert_eq(no_rec.payment_gap_cents, None)
  assert_eq(no_rec.invoice_gap_cents, Some(0L))
  assert_eq(no_rec.billed_vs_expected_cents, Some(500L))

  let pend = find_settlement(rep.settlements, "INV-PENDING-ONLY").unwrap()
  assert_eq(pend.classification, UnsettledOverbill)
  assert_eq(pend.settled_paid_cents, None)
  assert_eq(pend.payment_gap_cents, None)
  assert_eq(pend.pending_receipt_count, 1)

  let both = find_settlement(rep.settlements, "INV-UNSETTLED-BOTH").unwrap()
  assert_eq(both.classification, DetailSumMismatchAndUnsettledOverbill)
  assert_eq(both.invoice_gap_cents, Some(500L))
  assert_eq(both.billed_vs_expected_cents, Some(500L))
  assert_eq(both.payment_gap_cents, None)
}

///|
test "S5: compound anomaly (C-B=+500 and P-A=+500) keeps gaps separate without stacking to +1000, plus undercharge & multi-receipt netting" {
  let rule = @freight_invoice_checker.default_cm_kg_rule()
  let parcels = @freight_invoice_checker.parse_parcels_csv(
    "shipment_id,parcel_id,length,width,height,length_unit,actual_weight,weight_unit\nSHP-1,P1,40,30,50,cm,5,kg\n",
  )
  let contracts = @freight_invoice_checker.parse_contract_pricings_csv(
    "shipment_id,currency,rate_per_unit_cents,fuel_bps,fixed_surcharge_cents,fixed_discount_cents\nSHP-1,USD,1000,0,1500,500\n",
  )
  let headers = @freight_invoice_checker.parse_invoice_headers_csv(
    "invoice_id,shipment_id,currency,stated_total_cents\n" +
    "INV-BOTH,SHP-1,USD,13500\n" +
    "INV-UNDER,SHP-1,USD,12500\n" +
    "INV-REFUND-NET,SHP-1,USD,13500\n",
  )
  let charges = @freight_invoice_checker.parse_charge_lines_csv(
    "invoice_id,line_key,charge_type,currency,amount_cents\n" +
    "INV-BOTH,L1,BASE_FREIGHT,USD,12000\n" +
    "INV-BOTH,L2,FUEL,USD,1500\n" +
    "INV-BOTH,L3,REBATE,USD,-500\n" +
    "INV-UNDER,L1,BASE_FREIGHT,USD,11500\n" +
    "INV-UNDER,L2,FUEL,USD,1500\n" +
    "INV-UNDER,L3,REBATE,USD,-500\n" +
    "INV-REFUND-NET,L1,BASE_FREIGHT,USD,12500\n" +
    "INV-REFUND-NET,L2,FUEL,USD,1500\n" +
    "INV-REFUND-NET,L3,REBATE,USD,-500\n",
  )
  let receipts = @freight_invoice_checker.parse_payment_receipts_csv(
    "invoice_id,receipt_id,currency,net_paid_cents,settlement_status\n" +
    // Paid 10000 + 3500 = 13500 (with an exact duplicate of PAY-B1 that must be counted once)
    "INV-BOTH,PAY-B1,USD,10000,settled\n" +
    "INV-BOTH,PAY-B1,USD,10000,settled\n" +
    "INV-BOTH,PAY-B2,USD,3500,settled\n" +
    // Undercharge: paid 12500 vs expected 13000 => payment_gap = -500
    "INV-UNDER,PAY-U1,USD,12500,settled\n" +
    // Paid 13500 then carrier refunded -500 => net settled P = 13000 => Matched!
    "INV-REFUND-NET,PAY-N1,USD,13500,settled\n" +
    "INV-REFUND-NET,PAY-N2,USD,-500,settled\n",
  )

  let rep = @freight_invoice_checker.audit_settlements(
    rule, parcels, contracts, headers, charges, receipts,
  )

  let s_both = find_settlement(rep.settlements, "INV-BOTH").unwrap()
  assert_eq(s_both.classification, DetailSumMismatchAndOvercharge)
  assert_eq(s_both.invoice_gap_cents, Some(500L))
  assert_eq(s_both.payment_gap_cents, Some(500L))
  assert_eq(s_both.settled_paid_cents, Some(13500L))
  assert_eq(s_both.duplicate_receipts.length(), 1)

  let s_under = find_settlement(rep.settlements, "INV-UNDER").unwrap()
  assert_eq(s_under.classification, CarrierUndercharge)
  assert_eq(s_under.invoice_gap_cents, Some(0L))
  assert_eq(s_under.payment_gap_cents, Some(-500L))

  let s_net = find_settlement(rep.settlements, "INV-REFUND-NET").unwrap()
  assert_eq(s_net.classification, SettlementMatched)
  assert_eq(s_net.settled_paid_cents, Some(13000L))
  assert_eq(s_net.payment_gap_cents, Some(0L))
}

///|
test "S6: fail-closed blocking on receipt conflict, currency mismatch, non-exact cent, invalid rate, invoice conflict, and overflow" {
  let rule = @freight_invoice_checker.default_cm_kg_rule()
  let parcels = @freight_invoice_checker.parse_parcels_csv(
    "shipment_id,parcel_id,length,width,height,length_unit,actual_weight,weight_unit\n" +
    "SHP-1,P1,40,30,50,cm,5,kg\n" +
    "SHP-HALF,P2,20,20,20,cm,8.01,kg\n" +
    "SHP-HUGE,P3,40,30,50,cm,5,kg\n",
  )
  let contracts : Array[@freight_invoice_checker.ContractPricingInput] = [
    {
      source_row: 2,
      shipment_id: "SHP-1",
      currency: "USD",
      rate_per_unit_cents: Some(1000L),
      fuel_bps: Some(0L),
      fixed_surcharge_cents: Some(1500L),
      fixed_discount_cents: Some(500L),
      raw_rate: "1000",
    },
    // 8.5 kg * 3 cents/kg = 25.5 cents => non-exact cent must block!
    {
      source_row: 3,
      shipment_id: "SHP-HALF",
      currency: "USD",
      rate_per_unit_cents: Some(3L),
      fuel_bps: Some(0L),
      fixed_surcharge_cents: Some(0L),
      fixed_discount_cents: Some(0L),
      raw_rate: "3",
    },
    // 12 kg * 1_000_000_000_000_000_000 cents/kg => Int64 overflow must block!
    {
      source_row: 4,
      shipment_id: "SHP-HUGE",
      currency: "USD",
      rate_per_unit_cents: Some(1_000_000_000_000_000_000L),
      fuel_bps: Some(0L),
      fixed_surcharge_cents: Some(0L),
      fixed_discount_cents: Some(0L),
      raw_rate: "1000000000000000000",
    },
  ]
  let headers = @freight_invoice_checker.parse_invoice_headers_csv(
    "invoice_id,shipment_id,currency,stated_total_cents\n" +
    "INV-RCONF,SHP-1,USD,13500\n" +
    "INV-RFX,SHP-1,USD,13500\n" +
    "INV-FRAC,SHP-HALF,USD,26\n" +
    "INV-OVF,SHP-HUGE,USD,100\n" +
    "INV-BADSTAT,SHP-1,USD,13500\n",
  )
  let charges = @freight_invoice_checker.parse_charge_lines_csv(
    "invoice_id,line_key,charge_type,currency,amount_cents\n" +
    "INV-RCONF,L1,BASE,USD,13500\n" +
    "INV-RFX,L1,BASE,USD,13500\n" +
    "INV-FRAC,L1,BASE,USD,26\n" +
    "INV-OVF,L1,BASE,USD,100\n" +
    "INV-BADSTAT,L1,BASE,USD,13500\n",
  )
  let receipts = @freight_invoice_checker.parse_payment_receipts_csv(
    "invoice_id,receipt_id,currency,net_paid_cents,settlement_status\n" +
    "INV-RCONF,RC1,USD,13500,settled\n" +
    "INV-RCONF,RC1,USD,13000,settled\n" +
    "INV-RFX,RF1,EUR,13500,settled\n" +
    "INV-BADSTAT,BS1,USD,13500,maybe\n",
  )

  let rep = @freight_invoice_checker.audit_settlements(
    rule, parcels, contracts, headers, charges, receipts,
  )

  let rconf = find_settlement(rep.settlements, "INV-RCONF").unwrap()
  assert_eq(rconf.classification, SettlementBlocked)
  assert_eq(rconf.invoice_gap_cents, None)
  assert_eq(rconf.payment_gap_cents, None)
  assert_true(find_settlement_issue(rconf.issues, ReceiptConflict))

  let rfx = find_settlement(rep.settlements, "INV-RFX").unwrap()
  assert_eq(rfx.classification, SettlementBlocked)
  assert_true(find_settlement_issue(rfx.issues, CurrencyMismatch))

  let frac = find_settlement(rep.settlements, "INV-FRAC").unwrap()
  assert_eq(frac.classification, SettlementBlocked)
  assert_true(find_settlement_issue(frac.issues, NonExactContractAmount))

  let ovf = find_settlement(rep.settlements, "INV-OVF").unwrap()
  assert_eq(ovf.classification, SettlementBlocked)
  assert_true(find_settlement_issue(ovf.issues, ArithmeticOverflow))

  let badstat = find_settlement(rep.settlements, "INV-BADSTAT").unwrap()
  assert_eq(badstat.classification, SettlementBlocked)
  assert_true(find_settlement_issue(badstat.issues, InvalidSettlementStatus))
}

///|
test "S7: full settlement pipeline is invariant under input row reversal and renders valid Markdown/JSON" {
  let rule = @freight_invoice_checker.default_cm_kg_rule()
  let parcels = @freight_invoice_checker.parse_parcels_csv(
    "shipment_id,parcel_id,length,width,height,length_unit,actual_weight,weight_unit\n" +
    "SHP-135,P1,40,30,50,cm,5,kg\n" +
    "001,A,40,30,50,cm,5,kg\n" +
    "001,B,20,20,20,cm,8.01,kg\n",
  )
  let contracts = @freight_invoice_checker.parse_contract_pricings_csv(
    "shipment_id,currency,rate_per_unit_cents,fuel_bps,fixed_surcharge_cents,fixed_discount_cents\n" +
    "SHP-135,USD,1000,0,1500,500\n" +
    "001,CNY,1000,1000,0,550\n",
  )
  let headers = @freight_invoice_checker.parse_invoice_headers_csv(
    "invoice_id,shipment_id,currency,stated_total_cents\n" +
    "INV-A,SHP-135,USD,13500\n" +
    "INV-B,SHP-135,USD,13500\n" +
    "001,001,CNY,24050\n",
  )
  let charges = @freight_invoice_checker.parse_charge_lines_csv(
    "invoice_id,line_key,charge_type,currency,amount_cents\n" +
    "INV-A,L1,BASE,USD,12500\n" +
    "INV-A,L2,FUEL,USD,1500\n" +
    "INV-A,L3,REBATE,USD,-500\n" +
    "INV-B,L1,BASE,USD,12000\n" +
    "INV-B,L2,FUEL,USD,1500\n" +
    "INV-B,L3,REBATE,USD,-500\n" +
    "001,F1,BASE,CNY,21000\n" +
    "001,F2,FUEL,CNY,2100\n" +
    "001,F3,REMOTE,CNY,1500\n" +
    "001,F4,REBATE,CNY,-550\n",
  )
  let receipts = @freight_invoice_checker.parse_payment_receipts_csv(
    "invoice_id,receipt_id,currency,net_paid_cents,settlement_status\n" +
    "INV-A,PA1,USD,10000,settled\n" +
    "INV-A,PA2,USD,3500,settled\n" +
    "INV-B,PB1,USD,13000,settled\n" +
    "001,P001,CNY,24050,settled\n",
  )

  let rep1 = @freight_invoice_checker.audit_settlements(
    rule, parcels, contracts, headers, charges, receipts,
  )
  let p_rev = parcels.copy()
  p_rev.rev_in_place()
  let c_rev = contracts.copy()
  c_rev.rev_in_place()
  let h_rev = headers.copy()
  h_rev.rev_in_place()
  let ch_rev = charges.copy()
  ch_rev.rev_in_place()
  let r_rev = receipts.copy()
  r_rev.rev_in_place()
  let rep2 = @freight_invoice_checker.audit_settlements(
    rule, p_rev, c_rev, h_rev, ch_rev, r_rev,
  )

  let md1 = @freight_invoice_checker.render_settlement_markdown_report(rep1)
  let md2 = @freight_invoice_checker.render_settlement_markdown_report(rep2)
  let js1 = @freight_invoice_checker.render_settlement_json_report(rep1)
  let js2 = @freight_invoice_checker.render_settlement_json_report(rep2)

  assert_eq(md1, md2)
  assert_eq(js1, js2)
  assert_true(md1.contains("CARRIER_OVERCHARGE"))
  assert_true(md1.contains("DETAIL_SUM_MISMATCH"))
  assert_true(js1.contains("\"payment_gap_cents\":500"))
  assert_true(js1.contains("\"invoice_gap_cents\":500"))
}

///|
test "S8: GCD-cancelled exact_mul_div avoids spurious intermediate overflow while still blocking true Int64 overflow" {
  let pricing_large : @freight_invoice_checker.ContractPricingInput = {
    source_row: 2,
    shipment_id: "SHP-HALF-HUGE",
    currency: "USD",
    rate_per_unit_cents: Some(8_000_000_000_000_000_000L),
    fuel_bps: Some(0L),
    fixed_surcharge_cents: Some(0L),
    fixed_discount_cents: Some(0L),
    raw_rate: "8000000000000000000",
  }
  // 0.5 kg * 8_000_000_000_000_000_000 cents/kg = 4_000_000_000_000_000_000 cents (exact & fits in Int64)
  let ok_half = @freight_invoice_checker.compute_contract_expected_cents(
    500_000L, pricing_large,
  )
  match ok_half {
    Ok((base, fuel, surch, disc, total)) => {
      assert_eq(base, 4_000_000_000_000_000_000L)
      assert_eq(fuel, 0L)
      assert_eq(surch, 0L)
      assert_eq(disc, 0L)
      assert_eq(total, 4_000_000_000_000_000_000L)
    }
    Err(_) => fail("0.5 kg * 8e18 should not spuriously overflow")
  }

  // 0.5 kg * 8e18 with 25% fuel_bps (2500 bps) => base=4e18, fuel=1e18, total=5e18 (exact & fits in Int64)
  let pricing_fuel : @freight_invoice_checker.ContractPricingInput = {
    source_row: 3,
    shipment_id: "SHP-HALF-FUEL",
    currency: "USD",
    rate_per_unit_cents: Some(8_000_000_000_000_000_000L),
    fuel_bps: Some(2500L),
    fixed_surcharge_cents: Some(0L),
    fixed_discount_cents: Some(0L),
    raw_rate: "8000000000000000000",
  }
  match
    @freight_invoice_checker.compute_contract_expected_cents(
      500_000L, pricing_fuel,
    ) {
    Ok((base, fuel, _, _, total)) => {
      assert_eq(base, 4_000_000_000_000_000_000L)
      assert_eq(fuel, 1_000_000_000_000_000_000L)
      assert_eq(total, 5_000_000_000_000_000_000L)
    }
    Err(_) => fail("0.5 kg * 8e18 with 25% fuel should fit in Int64")
  }

  // 1.5 kg * 8e18 = 12e18 > MAX_INT64 => true overflow MUST block
  match
    @freight_invoice_checker.compute_contract_expected_cents(
      1_500_000L, pricing_large,
    ) {
    Ok(_) => fail("1.5 kg * 8e18 must fail with ArithmeticOverflow")
    Err(errs) => assert_true(find_settlement_issue(errs, ArithmeticOverflow))
  }
}
