# Baseline

Recorded before any patch work. The installed runtime under `..\..\app` has
27 files, 70,960,846 bytes.

Key SHA-256 values:

| File | SHA-256 |
| --- | --- |
| Zmxyol_Launcher.exe | 9CD14DF8B324F3BACF07DF11CF8126D6350D0D4424A5DD0851FB940E4B0F805F |
| zmxy_online.exe | 263AB43B721D84B06118FD6F17ED6364FA75D1B99E2862E3C9EA3A800C99D6F5 |
| zmair.swf | A893F0FAD5197ACD72F5733A2CBF3D0AFEE4AA6E4C9F29CF45469B57B0444A01 |
| META-INF/AIR/application.xml | 765BEDC992DD3864B92BAF5647BAA8B67CA9C51034C38C064C9C3BE34A4BAD75 |
| META-INF/AIR/hash | 7A0395E5126258CFE96810B317A07ED65D83A12D9DD1E091167F347DAB24DE31 |
| META-INF/signatures.xml | 4103ACB0322069E48660A7CAB98101A51DED1FB070B5EEA9F464482C9575BFC6 |
| log.txt | 05CE19939877F05293273B49616F990504203330BF2F0B4E254D6AE2CDE297F2 |

The launcher expects its runtime at the legacy LocalAppData path. That path is
currently an NTFS junction to our F: app directory; it is not a second copy.
The original desktop shortcut targets the legacy path and should keep working.

