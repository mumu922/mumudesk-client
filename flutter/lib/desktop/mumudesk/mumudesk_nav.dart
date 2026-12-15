import 'package:get/get.dart';

enum MuMuSection { tabs, account }

final Rx<MuMuSection> mumuSection = MuMuSection.tabs.obs;
