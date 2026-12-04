# Radio recording script - Reaper Sim

Read with `python -P tools/sfx/record_lines.py` (hold SPACE to talk, PLAY RADIO to hear it as the game will,
ACCEPT to use the disguised take). Record **clean**: the game adds the radio effects. The numbers stay the same
when lines are added. Written by tools/sfx/radio_lines.py.

## How to record

- **Room:** quiet and soft (curtains, a bed, clothes). Fans and air conditioning off.
- **Microphone:** a hand's width (15-20 cm) from your mouth, a little to the side so breath doesn't hit it.
- **Level:** firm radio voice, not shouting. The meter should move well into the green, never red.
- **Takes:** record again as often as you like; ACCEPT uses the take you last heard.

## Delivery

Radio procedure: short and calm, even when it's urgent. Pause slightly at each full stop. Say letters separately where
written (S-P-I, P-I-D, C-D-E, I-D). "R two-one" is the drone, "Spartan two-one" the ground controller.

## OPS - Operations centre. Calm, measured, unhurried; the voice that runs the mission.

| # | Say this | Shows on screen as | Status |
|---|---|---|---|
| 01 | R two-one, Ops. You are on station over Village West. Establish overwatch of compound Alpha, marked on your map. Weapons hold. | R21, OPS. YOU ARE ON STATION OVER VILLAGE WEST. ESTABLISH OVERWATCH OF COMPOUND ALPHA, MARKED ON YOUR MAP. WEAPONS HOLD. | recorded |
| 02 | R two-one, Ops. Pickup is mobile. Stay with it. Loiter at S-P-I will keep you overhead. | R21, OPS. PICKUP IS MOBILE. STAY WITH IT. LOITER AT SPI WILL KEEP YOU OVERHEAD. | recorded |
| 03 | R two-one, Ops. Vehicle has stopped. Watch who gets out. | R21, OPS. VEHICLE HAS STOPPED. WATCH WHO GETS OUT. | recorded |
| 04 | R two-one, Ops. Looks like he has gone inside. Report the compound. | R21, OPS. LOOKS LIKE HE HAS GONE INSIDE. REPORT THE COMPOUND. | recorded |
| 05 | Copy P-I-D. That is our courier. Maintain custody. | COPY PID. THAT IS OUR COURIER. MAINTAIN CUSTODY. | recorded |
| 06 | Negative. That is not the courier. | NEGATIVE. THAT IS NOT THE COURIER. | recorded |
| 07 | Copy. Beddown location logged. | COPY. BEDDOWN LOCATION LOGGED. | recorded |
| 08 | Negative. That is not where he went in. | NEGATIVE. THAT IS NOT WHERE HE WENT IN. | recorded |
| 09 | R two-one, Ops. Good work. Beddown location passed to Intel. Mission complete. | R21, OPS. GOOD WORK. BEDDOWN LOCATION PASSED TO INTEL. MISSION COMPLETE. | recorded |
| 10 | R two-one, Ops. We've lost him. Mission failed. Return to the orbit. | R21, OPS. WE'VE LOST HIM. MISSION FAILED. RETURN TO THE ORBIT. | recorded |
| 11 | Cleared hot. One weapon. | WEAPON, CLEARED HOT. CDE n. CLEARANCE VALID n SECONDS, ONE WEAPON. | recorded |
| 12 | Copy, confirmed. | COPY, CONFIRMED. | recorded |
| 13 | Negative P-I-D. Track him and hold him until he is identified, then say again. | NEGATIVE PID. TRACK HIM AND HOLD HIM UNTIL HE IS IDENTIFIED, THEN SAY AGAIN. | recorded |
| 14 | Negative. C-D-E too high, civilians in the effect radius. Hold and reassess. | NEGATIVE. CDE n: n CIVILIANS IN THE EFFECT RADIUS, n NEAR. HOLD AND REASSESS. | recorded |
| 15 | Negative. No positive I-D on that target. Track it until identified. | NEGATIVE. NO POSITIVE ID ON THAT TARGET. TRACK IT UNTIL IDENTIFIED. | recorded |
| 16 | Negative. No weapon selected. | NEGATIVE. NO WEAPON SELECTED. | recorded |
| 17 | Negative. That is not your target. | NEGATIVE. THAT IS NOT YOUR TARGET. | recorded |
| 18 | Negative. Weapons hold. | NEGATIVE. WEAPONS HOLD. | recorded |
| 19 | Negative. Your aim point is not on a designated target. | NEGATIVE. YOUR AIM POINT IS NOT ON A DESIGNATED TARGET. | recorded |
| 20 | Standby. Nothing to report on yet. | STANDBY. NOTHING TO REPORT ON YET. | recorded |
| 21 | Unable to confirm at that F-O-V. Zoom in and say again. | UNABLE TO CONFIRM AT THAT FOV. ZOOM IN AND SAY AGAIN. | recorded |
| 29 | R two-one, Ops. Sedan is mobile, heading East through the market. Stay with him. | R21, OPS. SEDAN IS MOBILE, HEADING EAST THROUGH THE MARKET. STAY WITH HIM. | ElevenLabs |
| 30 | R two-one, Ops. He has gone into a workshop on the East side. Watch all the exits. | R21, OPS. HE HAS GONE INTO A WORKSHOP ON THE EAST SIDE. WATCH ALL THE EXITS. | ElevenLabs |
| 54 | R two-one, Ops. Your target is Jackal, at compound Charlie on the West side of the Town. Weapons tight. Spartan two-one has control of release. | R21, OPS. YOUR TARGET IS JACKAL, AT COMPOUND CHARLIE ON THE WEST SIDE OF THE TOWN. WEAPONS TIGHT. SPARTAN 21 HAS CONTROL OF RELEASE. | ElevenLabs |
| 62 | Negative. Nothing there. Keep looking. | NEGATIVE. NOTHING THERE. KEEP LOOKING. | ElevenLabs |
| 63 | Copy. Team beddown logged. | COPY. TEAM BEDDOWN LOGGED. | ElevenLabs |
| 64 | Negative. That is not where they went. | NEGATIVE. THAT IS NOT WHERE THEY WENT. | ElevenLabs |
| 65 | R two-one, Ops. Dusty is through. Mission complete. | R21, OPS. DUSTY IS THROUGH. MISSION COMPLETE. | ElevenLabs |
| 66 | R two-one, Ops. Dusty hit the device. Mission failed. | R21, OPS. DUSTY HIT THE DEVICE. MISSION FAILED. | ElevenLabs |
| 67 | Negative. Friendlies danger close. Hold. | NEGATIVE. FRIENDLIES DANGER CLOSE. HOLD. | ElevenLabs |
| 68 | Negative. Not in the Town. Wait for the open road. | NEGATIVE. NOT IN THE TOWN. WAIT FOR THE OPEN ROAD. | ElevenLabs |
| 76 | R two-one, Ops. Movement at Charlie. A man is heading for the blue sedan. | R21, OPS. MOVEMENT AT CHARLIE. A MAN IS HEADING FOR THE BLUE SEDAN. | ElevenLabs |
| 77 | R two-one, Ops. Dusty one departs Village South in about one two minutes, northbound on route blue. Sweep the route ahead of him and report any device. Weapons tight. | R21, OPS. DUSTY 1 DEPARTS VILLAGE SOUTH IN ABOUT ONE TWO MINUTES, NORTHBOUND ON ROUTE BLUE. SWEEP THE ROUTE AHEAD OF HIM AND REPORT ANY DEVICE. WEAPONS TIGHT. | ElevenLabs |
| 78 | R two-one, Ops. E-O-D has the device. Route blue is open. Good work. | R21, OPS. EOD HAS THE DEVICE. ROUTE BLUE IS OPEN. GOOD WORK. | ElevenLabs |
| 79 | Copy I-E-D. Dusty one, hold short. E-O-D is rolling. | COPY IED. DUSTY 1, HOLD SHORT. EOD IS ROLLING. | ElevenLabs |
| 83 | R two-one, Ops. Viper two, a mounted patrol with a J-tac, is leaving Village West eastbound on route gold. Overwatch him. If he calls for fire, you work for Viper two-one. Weapons tight. | R21, OPS. VIPER 2, A MOUNTED PATROL WITH A JTAC, IS LEAVING VILLAGE WEST EASTBOUND ON ROUTE GOLD. OVERWATCH HIM. IF HE CALLS FOR FIRE, YOU WORK FOR VIPER 2-1. WEAPONS TIGHT. | ElevenLabs |
| 119 | Negative. No re-attack until your B-D-A is in. | NEGATIVE. NO RE-ATTACK UNTIL YOUR BDA IS IN. | ElevenLabs |
| 120 | R two-one, Ops. Talon three-one, a pair of strike fighters, is inbound with a G-B-U one-two on compound Delta, East edge of Village East. Watch the impact, then we need your B-D-A. | R21, OPS. TALON 31, A PAIR OF STRIKE FIGHTERS, IS INBOUND WITH A GBU-12 ON COMPOUND DELTA, EAST EDGE OF VILLAGE EAST. WATCH THE IMPACT, THEN WE NEED YOUR BDA. | ElevenLabs |
| 121 | R two-one, Ops. Talon three-one is in hot. Thirty seconds. | R21, OPS. TALON 31 IS IN HOT. THIRTY SECONDS. | ElevenLabs |
| 122 | R two-one, Ops. Talon three-one reports impact. Send your B-D-A: structures, vehicles, persons down, and the state of the truck. | R21, OPS. TALON 31 REPORTS IMPACT. SEND YOUR BDA: STRUCTURES, VEHICLES, PERSONS DOWN, AND THE STATE OF THE TRUCK. | ElevenLabs |
| 123 | R two-one, Ops. Two men are going back to the truck. | R21, OPS. TWO MEN ARE GOING BACK TO THE TRUCK. | ElevenLabs |
| 124 | R two-one, Ops. The truck is mobile, heading West. Don't lose it. | R21, OPS. THE TRUCK IS MOBILE, HEADING WEST. DON'T LOSE IT. | ElevenLabs |
| 125 | R two-one, Ops. Splash. Keep eyes on and send the final B-D-A. | R21, OPS. SPLASH. KEEP EYES ON AND SEND THE FINAL BDA. | ElevenLabs |
| 126 | Copy B-D-A. Truck intact. Re-attack approved: P-I-D the truck and request clearance before it moves. | COPY BDA. TRUCK INTACT. RE-ATTACK APPROVED: PID THE TRUCK AND REQUEST CLEARANCE BEFORE IT MOVES. | ElevenLabs |
| 127 | Negative. Intel has the truck crew on the phone. The truck is not destroyed. Look again. | NEGATIVE. INTEL HAS THE TRUCK CREW ON THE PHONE. THE TRUCK IS NOT DESTROYED. LOOK AGAIN. | ElevenLabs |
| 128 | Copy final B-D-A. Good effect on target. | COPY FINAL BDA. GOOD EFFECT ON TARGET. | ElevenLabs |
| 129 | Negative. Say again the state of the truck. | NEGATIVE. SAY AGAIN THE STATE OF THE TRUCK. | ElevenLabs |
| 130 | Copy. Survivor's beddown logged. | COPY. SURVIVOR'S BEDDOWN LOGGED. | ElevenLabs |
| 131 | Negative. That is not where he went. | NEGATIVE. THAT IS NOT WHERE HE WENT. | ElevenLabs |
| 132 | R two-one, Ops. B-D-A complete, target destroyed. Good work. Mission complete. | R21, OPS. BDA COMPLETE, TARGET DESTROYED. GOOD WORK. MISSION COMPLETE. | ElevenLabs |
| 133 | R two-one, Ops. We've lost it. Mission failed. | R21, OPS. WE'VE LOST IT. MISSION FAILED. | ElevenLabs |
| 134 | Copy B-D-A. | COPY BDA. | ElevenLabs |
| 135 | Negative. Get eyes on the target area first, narrow or narrower, then say again. | NEGATIVE. GET EYES ON THE TARGET AREA FIRST, NARO OR NARROWER, THEN SAY AGAIN. | ElevenLabs |
| 136 | Negative. Other sources disagree on the primary target. Look again. | NEGATIVE. OTHER SOURCES DISAGREE ON THE PRIMARY TARGET. LOOK AGAIN. | ElevenLabs |

## INTEL - Intelligence cell. Crisp and factual; a little faster than OPS.

| # | Say this | Shows on screen as | Status |
|---|---|---|---|
| 22 | R two-one, Intel. Courier's phone is active at Alpha. Expect movement in the next five minutes. | R21, INTEL. COURIER'S PHONE IS ACTIVE AT ALPHA. EXPECT MOVEMENT IN THE NEXT FIVE MINUTES. | recorded |
| 23 | R two-one, Intel. Phone is moving. He should be coming out now. | R21, INTEL. PHONE IS MOVING. HE SHOULD BE COMING OUT NOW. | recorded |
| 69 | R two-one, Intel. Chatter from the Town. A team is moving out to the road. No vehicle description. | R21, INTEL. CHATTER FROM THE TOWN. A TEAM IS MOVING OUT TO THE ROAD. NO VEHICLE DESCRIPTION. | ElevenLabs |
| 137 | R two-one, Intel. One of them is on the move, walking away from the site. If you can, see where he goes. | R21, INTEL. ONE OF THEM IS ON THE MOVE, WALKING AWAY FROM THE SITE. IF YOU CAN, SEE WHERE HE GOES. | ElevenLabs |

## SPARTAN 21 - Ground controller (JTAC). Firm and clipped; short phrases.

| # | Say this | Shows on screen as | Status |
|---|---|---|---|
| 35 | Copy, new vehicle. Good eyes. | COPY, NEW VEHICLE. GOOD EYES. | ElevenLabs |
| 36 | Negative. That is not his vehicle. | NEGATIVE. THAT IS NOT HIS VEHICLE. | ElevenLabs |
| 37 | R two-one, Spartan two-one. Good effect on target. Jackal is down. Mission complete. | R21, SPARTAN 21. GOOD EFFECT ON TARGET. JACKAL IS DOWN. MISSION COMPLETE. | ElevenLabs |
| 38 | R two-one, Spartan two-one. He is gone. Mission failed. | R21, SPARTAN 21. HE IS GONE. MISSION FAILED. | ElevenLabs |
| 39 | Cleared hot. One weapon. | WEAPON, CLEARED HOT. CDE n. CLEARANCE VALID n SECONDS, ONE WEAPON. | ElevenLabs |
| 40 | Copy, confirmed. | COPY, CONFIRMED. | ElevenLabs |
| 41 | Negative P-I-D. Track him and hold him until he is identified, then say again. | NEGATIVE PID. TRACK HIM AND HOLD HIM UNTIL HE IS IDENTIFIED, THEN SAY AGAIN. | ElevenLabs |
| 42 | Negative. C-D-E too high, civilians in the effect radius. Hold and reassess. | NEGATIVE. CDE n: n CIVILIANS IN THE EFFECT RADIUS, n NEAR. HOLD AND REASSESS. | ElevenLabs |
| 43 | Negative. No positive I-D on that target. Track it until identified. | NEGATIVE. NO POSITIVE ID ON THAT TARGET. TRACK IT UNTIL IDENTIFIED. | ElevenLabs |
| 44 | Negative. No weapon selected. | NEGATIVE. NO WEAPON SELECTED. | ElevenLabs |
| 45 | Negative. Not in the Town. Wait for the open road. | NEGATIVE. NOT IN THE TOWN. WAIT FOR THE OPEN ROAD. | ElevenLabs |
| 46 | Negative. That is not your target. | NEGATIVE. THAT IS NOT YOUR TARGET. | ElevenLabs |
| 47 | Negative. Weapons hold. | NEGATIVE. WEAPONS HOLD. | ElevenLabs |
| 48 | Negative. Your aim point is not on a designated target. | NEGATIVE. YOUR AIM POINT IS NOT ON A DESIGNATED TARGET. | ElevenLabs |
| 49 | Standby. Nothing to report on yet. | STANDBY. NOTHING TO REPORT ON YET. | ElevenLabs |
| 50 | Unable to confirm at that F-O-V. Zoom in and say again. | UNABLE TO CONFIRM AT THAT FOV. ZOOM IN AND SAY AGAIN. | ElevenLabs |
| 55 | R two-one, Spartan two-one. He is clear of the Town. Engage on positive I-D, C-D-E one only. Request clearance when ready. | R21, SPARTAN 21. HE IS CLEAR OF THE TOWN. ENGAGE ON POSITIVE I-D, C-D-E ONE ONLY. REQUEST CLEARANCE WHEN READY. | ElevenLabs |
| 56 | R two-one, Spartan two-one. Copy P-I-D on Jackal. Keep him. | R21, SPARTAN 21. COPY PID ON JACKAL. KEEP HIM. | ElevenLabs |
| 57 | Negative. That is not Jackal. | NEGATIVE. THAT IS NOT JACKAL. | ElevenLabs |
| 70 | Negative. Friendlies danger close. Hold. | NEGATIVE. FRIENDLIES DANGER CLOSE. HOLD. | ElevenLabs |

## R21 - Your own crew (the drone). Short acknowledgements, matter-of-fact.

| # | Say this | Shows on screen as | Status |
|---|---|---|---|
| 24 | P-I-D courier at crosshair | PID COURIER AT CROSSHAIR | recorded |
| 25 | Report location at crosshair | REPORT LOCATION AT CROSSHAIR | recorded |
| 26 | Wilco | WILCO | recorded |
| 52 | He has switched vehicles | HE HAS SWITCHED VEHICLES | ElevenLabs |
| 53 | Request clearance | REQUEST CLEARANCE | ElevenLabs |
| 58 | P-I-D Jackal | PID JACKAL | ElevenLabs |
| 75 | I-E-D at crosshair | IED AT CROSSHAIR | ElevenLabs |
| 85 | Read back the 9-line | READ BACK THE 9-LINE | ElevenLabs |
| 86 | Contact at crosshair | CONTACT AT CROSSHAIR | ElevenLabs |
| 87 | In, request clearance | IN, REQUEST CLEARANCE | ElevenLabs |
| 117 | R two-one reads back. Elevation two-four-three-zero feet. North three-zero, two-four, five-four decimal nine. West zero-zero-five, four-six, zero-nine decimal six. Final attack heading two-four-zero to three-zero-zero. | R21 READS BACK: ELEVATION 2,430 FEET. N 30 24 54.9, W 005 46 09.6. FINAL ATTACK HEADING 240 TO 300. | ElevenLabs |
| 138 | B-D-A follows, as sent. | BDA: n STRUCTURES DESTROYED, n VEHICLES DESTROYED, n PERSONS DOWN. (PRIMARY TARGET ...) | ElevenLabs |

## DUSTY 1 - 

| # | Say this | Shows on screen as | Status |
|---|---|---|---|
| 80 | Ops, Dusty one. Rolling, northbound on blue. | OPS, DUSTY 1. ROLLING, NORTHBOUND ON BLUE. | ElevenLabs |
| 81 | Dusty one, copy. Holding short. Waiting on E-O-D. | DUSTY 1, COPY. HOLDING SHORT. WAITING ON EOD. | ElevenLabs |
| 82 | Contact I-E-D, contact I-E-D! Dusty one-one is hit! | CONTACT IED, CONTACT IED! DUSTY 1-1 IS HIT! | ElevenLabs |

## VIPER 2-1 - JTAC with a patrol under fire. Urgent but controlled, short phrases; gunfire nearby.

| # | Say this | Shows on screen as | Status |
|---|---|---|---|
| 88 | R two-one, Viper two-one. Rolling eastbound on gold, two vehicles. Keep your eyes north of the road. | R21, VIPER 2-1. ROLLING EASTBOUND ON GOLD, TWO VEHICLES. KEEP YOUR EYES NORTH OF THE ROAD. | ElevenLabs |
| 89 | R two-one, Viper two-one! Troops in contact, machine gun fire from the north, four hundred metres! Stand by for nine-line. | R21, VIPER 2-1! TROOPS IN CONTACT, MACHINE GUN FIRE FROM THE NORTH, FOUR HUNDRED METRES! STAND BY FOR NINE-LINE. | ElevenLabs |
| 91 | Readback correct. Call contact on the machine gun. | READBACK CORRECT. CALL CONTACT ON THE MACHINE GUN. | ElevenLabs |
| 92 | Good hits, good hits! The gun is down. One squirter running West for the Village. He's yours if you can take him in the open. | GOOD HITS, GOOD HITS! THE GUN IS DOWN. ONE SQUIRTER RUNNING WEST FOR THE VILLAGE. HE'S YOURS IF YOU CAN TAKE HIM IN THE OPEN. | ElevenLabs |
| 93 | Squirter is in the Village. Let him go. | SQUIRTER IS IN THE VILLAGE. LET HIM GO. | ElevenLabs |
| 94 | R two-one, Viper two-one. Contact is over, no friendly casualties. Mounting up. Thanks for the support. | R21, VIPER 2-1. CONTACT IS OVER, NO FRIENDLY CASUALTIES. MOUNTING UP. THANKS FOR THE SUPPORT. | ElevenLabs |
| 95 | R two-one, Viper two-one. They're breaking contact, running West for the Village. Take the gunner before he gets there. | R21, VIPER 2-1. THEY'RE BREAKING CONTACT, RUNNING WEST FOR THE VILLAGE. TAKE THE GUNNER BEFORE HE GETS THERE. | ElevenLabs |
| 96 | They're in the Village. We've lost them. No strikes in the Village. | THEY'RE IN THE VILLAGE. WE'VE LOST THEM. NO STRIKES IN THE VILLAGE. | ElevenLabs |
| 97 | That's your target. Call in with your heading. | THAT'S YOUR TARGET. CALL IN WITH YOUR HEADING. | ElevenLabs |
| 98 | Negative, that's not it. From line 6, look for the muzzle flashes. | NEGATIVE, THAT'S NOT IT. FROM LINE 6, LOOK FOR THE MUZZLE FLASHES. | ElevenLabs |
| 99 | R two-one, Viper two-one. Good work. Mission complete. | R21, VIPER 2-1. GOOD WORK. MISSION COMPLETE. | ElevenLabs |
| 100 | R two-one, Viper two-one. The enemy got away. Mission failed. | R21, VIPER 2-1. THE ENEMY GOT AWAY. MISSION FAILED. | ElevenLabs |
| 101 | Cleared hot. One weapon. | WEAPON, CLEARED HOT. CDE n. CLEARANCE VALID n SECONDS, ONE WEAPON. | ElevenLabs |
| 102 | Copy, confirmed. | COPY, CONFIRMED. | ElevenLabs |
| 103 | Negative P-I-D. Track him and hold him until he is identified, then say again. | NEGATIVE PID. TRACK HIM AND HOLD HIM UNTIL HE IS IDENTIFIED, THEN SAY AGAIN. | ElevenLabs |
| 104 | Negative. Call contact on the target first. | NEGATIVE. CALL CONTACT ON THE TARGET FIRST. | ElevenLabs |
| 105 | Negative. C-D-E too high, civilians in the effect radius. Hold and reassess. | NEGATIVE. CDE n: n CIVILIANS IN THE EFFECT RADIUS, n NEAR. HOLD AND REASSESS. | ElevenLabs |
| 106 | Negative. Friendlies danger close. Hold. | NEGATIVE. FRIENDLIES DANGER CLOSE. HOLD. | ElevenLabs |
| 107 | Negative. No positive I-D on that target. Track it until identified. | NEGATIVE. NO POSITIVE ID ON THAT TARGET. TRACK IT UNTIL IDENTIFIED. | ElevenLabs |
| 108 | Negative. No weapon selected. | NEGATIVE. NO WEAPON SELECTED. | ElevenLabs |
| 109 | Negative. Off heading. Check your final attack heading. | NEGATIVE. OFF HEADING. ATTACK HEADING %03d, FINAL ATTACK HEADING %03d TO %03d. | ElevenLabs |
| 110 | Negative. Read back lines 4, 6 and restrictions first. | NEGATIVE. READ BACK LINES 4, 6 AND RESTRICTIONS FIRST. | ElevenLabs |
| 111 | Negative. Stand by for a nine-line. | NEGATIVE. STAND BY FOR A NINE-LINE. | ElevenLabs |
| 112 | Negative. That is not your target. | NEGATIVE. THAT IS NOT YOUR TARGET. | ElevenLabs |
| 113 | Negative. Weapons hold. | NEGATIVE. WEAPONS HOLD. | ElevenLabs |
| 114 | Negative. Your aim point is not on a designated target. | NEGATIVE. YOUR AIM POINT IS NOT ON A DESIGNATED TARGET. | ElevenLabs |
| 115 | Standby. Nothing to report on yet. | STANDBY. NOTHING TO REPORT ON YET. | ElevenLabs |
| 116 | Unable to confirm at that F-O-V. Zoom in and say again. | UNABLE TO CONFIRM AT THAT FOV. ZOOM IN AND SAY AGAIN. | ElevenLabs |
| 118 | R two-one, Viper two-one, nine-line. Lines one through three, N-A. Elevation two-four-three-zero feet. Two fighters with a machine gun in the open, one rifleman fifty metres east. North three-zero, two-four, five-four decimal nine. West zero-zero-five, four-six, zero-nine decimal six. Mark, none. Friendlies south, four hundred. Egress N-A. Final attack heading two-four-zero to three-zero-zero. Read back four, six and restrictions. | R21, VIPER 2-1, NINE-LINE. LINES 1 TO 3 N/A. ELEVATION 2,430 FEET. TWO FIGHTERS WITH A MACHINE GUN IN THE OPEN, ONE RIFLEMAN 50 METRES EAST. N 30 24 54.9, W 005 46 09.6. MARK NONE. FRIENDLIES SOUTH 400. EGRESS N/A. FINAL ATTACK HEADING 240 TO 300. READ BACK 4, 6 AND RESTRICTIONS. | ElevenLabs |

## Notes

- Lines with numbers in them (CLEARED HOT, the CDE refusal) are spoken the same way every time; the exact numbers only show on screen.
- Voice every station yourself (the recorder moves each station's pitch and formants differently), or only some; the rest keep their ElevenLabs voices.
