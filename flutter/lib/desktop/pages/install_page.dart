import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_theme.dart';
import 'package:flutter_hbb/desktop/widgets/install_directory_confirmation.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:path/path.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:window_manager/window_manager.dart';

class InstallPage extends StatefulWidget {
  const InstallPage({Key? key}) : super(key: key);

  @override
  State<InstallPage> createState() => _InstallPageState();
}

class _InstallPageState extends State<InstallPage> {
  final tabController = DesktopTabController(tabType: isMuMuDeskWindows ? DesktopTabType.install : DesktopTabType.main);

  _InstallPageState() {
    Get.put<DesktopTabController>(tabController);
    const label = "install";
    tabController.add(TabInfo(
        key: label,
        label: label,
        closable: false,
        page: _InstallPageBody(
          key: const ValueKey(label),
        )));
  }

  @override
  void dispose() {
    super.dispose();
    Get.delete<DesktopTabController>();
  }

  @override
  Widget build(BuildContext context) {
    return DragToResizeArea(
      resizeEdgeSize: stateGlobal.resizeEdgeSize.value,
      enableResizeEdges: windowManagerEnableResizeEdges,
      child: Container(
        child: Scaffold(
            backgroundColor: Theme.of(context).colorScheme.background,
            body: DesktopTab(controller: tabController)),
      ),
    );
  }
}

class _InstallPageBody extends StatefulWidget {
  const _InstallPageBody({Key? key}) : super(key: key);

  @override
  State<_InstallPageBody> createState() => _InstallPageBodyState();
}

class _InstallPageBodyState extends State<_InstallPageBody>
    with WindowListener {
  static const _printerStatusTimeout = Duration(seconds: 5);

  late final TextEditingController controller;
  final RxBool startmenu = true.obs;
  final RxBool desktopicon = true.obs;
  final RxBool printer = false.obs;
  final RxBool vigemBus = false.obs;
  final RxBool showProgress = false.obs;
  final RxBool btnEnabled = true.obs;
  final RxBool cancelEnabled = true.obs;

  // todo move to theme.
  final buttonStyle = OutlinedButton.styleFrom(
    textStyle: TextStyle(fontSize: 14, fontWeight: FontWeight.normal),
    padding: EdgeInsets.symmetric(vertical: 15, horizontal: 12),
  );

  _InstallPageBodyState() {
    controller = TextEditingController(text: bind.installInstallPath());
    final installOptions = jsonDecode(bind.installInstallOptions());
    startmenu.value = installOptions['STARTMENUSHORTCUTS'] != '0';
    desktopicon.value = installOptions['DESKTOPSHORTCUTS'] != '0';
    printer.value = installOptions['PRINTER'] == '1';
  }

  Future<void> _loadPrinterStatus() async {
    btnEnabled.value = false;
    showProgress.value = true;
    try {
      final status = await bind
          .mainGetCommon(key: 'is-printer-installed')
          .timeout(_printerStatusTimeout);
      printer.value = status == 'true';
      if (status != 'true' && status != 'false') {
        debugPrint('Failed to check printer installation status: $status');
      }
    } catch (e) {
      printer.value = false;
      debugPrint('Failed to check printer installation status: $e');
    } finally {
      showProgress.value = false;
      btnEnabled.value = true;
    }
  }

  @override
  void initState() {
    windowManager.addListener(this);
    super.initState();
    if (printer.value) {
      _loadPrinterStatus();
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowClose() {
    gFFI.close();
    super.onWindowClose();
    windowManager.setPreventClose(false);
    windowManager.close();
  }

  InkWell Option(RxBool option, {String label = ''}) {
    return InkWell(
      // todo mouseCursor: "SystemMouseCursors.forbidden" or no cursor on btnEnabled == false
      borderRadius: BorderRadius.circular(6),
      onTap: () => btnEnabled.value ? option.value = !option.value : null,
      child: Row(
        children: [
          Obx(
            () => Checkbox(
              visualDensity: VisualDensity(horizontal: -4, vertical: -4),
              value: option.value,
              onChanged: (v) =>
                  btnEnabled.value ? option.value = !option.value : null,
            ).marginOnly(right: 8),
          ),
          Expanded(
            child: Text(translate(label)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double em = 13;
    final isDarkTheme = MyTheme.currentThemeMode() == ThemeMode.dark;
    final privacyUrl = isCustomClient
        ? 'https://github.com/mumu922/mumudesk-client/blob/main/README.md'
        : 'https://rustdesk.com/privacy.html';
    if (isMuMuDeskWindows) return _windowsSetup(privacyUrl);
    return Scaffold(
        backgroundColor: null,
        body: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(translate('Installation'),
                  style: Theme.of(context).textTheme.headlineMedium),
              Table(
                columnWidths: const {
                  0: IntrinsicColumnWidth(),
                  2: IntrinsicColumnWidth(),
                },
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                children: [
                  TableRow(
                    children: [
                      Text('${translate('Installation Path')}:')
                          .marginOnly(right: 10),
                      TextField(
                        controller: controller,
                        readOnly: true,
                        decoration: InputDecoration(
                          contentPadding: EdgeInsets.all(0.75 * em),
                        ),
                      ).workaroundFreezeLinuxMint().marginOnly(right: 10),
                      Obx(
                        () => OutlinedButton.icon(
                          icon: Icon(Icons.folder_outlined, size: 16),
                          onPressed:
                              btnEnabled.value ? selectInstallPath : null,
                          style: buttonStyle,
                          label: Text(translate('Change Path')),
                        ),
                      ),
                    ],
                  ),
                  TableRow(
                    children: [
                      const SizedBox.shrink(),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: controller,
                        builder: (context, value, child) =>
                            InstallDirectoryWarning(directoryPath: value.text),
                      ).marginOnly(right: 10),
                      const SizedBox.shrink(),
                    ],
                  ),
                ],
              ).marginSymmetric(vertical: 2 * em),
              Option(startmenu, label: 'Create start menu shortcuts')
                  .marginOnly(bottom: 7),
              Option(desktopicon, label: 'Create desktop icon')
                  .marginOnly(bottom: 7),
              Option(printer, label: 'Install {$appName} Printer'),
              Container(
                  padding: EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isDarkTheme
                        ? Color.fromARGB(135, 87, 87, 90)
                        : Colors.grey[100],
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.grey),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline_rounded, size: 32)
                          .marginOnly(right: 16),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(translate('agreement_tip'))
                              .marginOnly(bottom: em),
                          InkWell(
                            hoverColor: Colors.transparent,
                            onTap: () => launchUrlString(privacyUrl),
                            child: Tooltip(
                              message: privacyUrl,
                              child: Row(children: [
                                Icon(Icons.launch_outlined, size: 16)
                                    .marginOnly(right: 5),
                                Text(
                                  translate('End-user license agreement'),
                                  style: const TextStyle(
                                      decoration: TextDecoration.underline),
                                )
                              ]),
                            ),
                          ),
                        ],
                      )
                    ],
                  )).marginSymmetric(vertical: 2 * em),
              Row(
                children: [
                  Expanded(
                    // NOT use Offstage to wrap LinearProgressIndicator
                    child: Obx(() => showProgress.value
                        ? LinearProgressIndicator().marginOnly(right: 10)
                        : Offstage()),
                  ),
                  Obx(
                    () => OutlinedButton.icon(
                      icon: Icon(Icons.close_rounded, size: 16),
                      label: Text(translate('Cancel')),
                      onPressed: cancelEnabled.value
                          ? () => windowManager.close()
                          : null,
                      style: buttonStyle,
                    ).marginOnly(right: 10),
                  ),
                  Obx(
                    () => ElevatedButton.icon(
                      icon: Icon(Icons.done_rounded, size: 16),
                      label: Text(translate('Accept and Install')),
                      onPressed: btnEnabled.value ? install : null,
                      style: buttonStyle,
                    ),
                  ),
                  Offstage(
                    offstage: bind.installShowRunWithoutInstall(),
                    child: Obx(
                      () => OutlinedButton.icon(
                        icon: Icon(Icons.screen_share_outlined, size: 16),
                        label: Text(translate('Run without install')),
                        onPressed: btnEnabled.value
                            ? () => bind.installRunWithoutInstall()
                            : null,
                        style: buttonStyle,
                      ).marginOnly(left: 10),
                    ),
                  ),
                ],
              )
            ],
          ).paddingSymmetric(horizontal: 4 * em, vertical: 3 * em),
        ));
  }

  Widget _windowsSetup(String privacyUrl) {
    Widget choice(RxBool value, String title, String subtitle, IconData icon) {
      return Expanded(child: Obx(() => Material(
        color: value.value ? MuMuPalette.mint : MuMuPalette.surfaceMuted,
        borderRadius: BorderRadius.circular(15),
        child: CheckboxListTile(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          secondary: Icon(icon, size: 21, color: MuMuPalette.tealDark),
          title: Text(title, style: muMuText(fontSize: 13, fontWeight: FontWeight.w700)),
          subtitle: Text(subtitle,
              style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted)),
          value: value.value,
          onChanged: btnEnabled.value ? (checked) => value.value = checked == true : null,
        ),
      )));
    }

    return Scaffold(
      backgroundColor: MuMuPalette.cream,
      body: Column(children: [
        Expanded(child: ListView(
          padding: const EdgeInsets.fromLTRB(32, 15, 32, 8),
          children: [
            Row(children: [
              const MuMuCat(size: 65, paws: true),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('安装MuMuDesk', style: muMuText(fontSize: 23, fontWeight: FontWeight.w800)),
                Text('$kMuMuAppVersionLabel   ·   Windows x64', style: muMuText(fontSize: 12, color: MuMuPalette.inkMuted)),
              ])),
              if (!bind.installShowRunWithoutInstall()) Obx(() => TextButton.icon(
                onPressed: btnEnabled.value ? () => bind.installRunWithoutInstall() : null,
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('仅运行一次'))),
            ]),
            const SizedBox(height: 12),
            MuMuSettingsCard(title: '安装位置', icon: Icons.folder_rounded,
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
              children: [
                Row(children: [
                  Expanded(child: TextField(controller: controller, readOnly: true,
                    style: muMuText(fontSize: 13),
                    decoration: const InputDecoration(isDense: true))),
                  const SizedBox(width: 12),
                  Obx(() => OutlinedButton(
                    onPressed: btnEnabled.value ? selectInstallPath : null,
                    child: const Text('更改目录'))),
                ]),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: controller, builder: (_, value, __) =>
                      InstallDirectoryWarning(directoryPath: value.text)),
              ]),
            Row(children: [
              choice(startmenu, '开始菜单', '创建快捷方式', Icons.apps_rounded),
              const SizedBox(width: 10),
              choice(desktopicon, '桌面图标', '从桌面打开沐木', Icons.desktop_windows_rounded),
            ]),
            const SizedBox(height: 9),
            Row(children: [
              choice(printer, '远程打印机', '在连接的电脑上打印', Icons.print_rounded),
              const SizedBox(width: 10),
              choice(vigemBus, 'ViGEmBus 手柄驱动', '被控端接收手柄输入时需要', Icons.sports_esports_rounded),
            ]),
            const SizedBox(height: 10),
            Text('驱动随包提供。安装时可能需要管理员确认，若系统提示重启，请先保存工作。',
                style: muMuText(fontSize: 12, color: MuMuPalette.inkMuted)),
          ],
        )),
        Obx(() => showProgress.value ? const LinearProgressIndicator(minHeight: 3) : const SizedBox(height: 3)),
        Material(color: MuMuPalette.surface, child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Row(children: [
            Expanded(child: Wrap(children: [
              TextButton(onPressed: () => launchUrlString(privacyUrl),
                  child: const Text('使用说明与隐私政策')),
              TextButton(onPressed: () => launchUrlString('https://github.com/mumu922/mumudesk-client/blob/main/LICENCE'),
                  child: const Text('开源许可')),
            ])),
            Obx(() => OutlinedButton(onPressed: cancelEnabled.value ? () => windowManager.close() : null,
                child: const Text('取消'))),
            const SizedBox(width: 12),
            Obx(() => FilledButton.icon(
                onPressed: btnEnabled.value ? install : null,
                icon: const Icon(Icons.check_circle_outline, size: 18),
                label: const Text('同意并安装'))),
          ]),
        )),
      ]),
    );
  }

  Future<void> install() async {
    if (!btnEnabled.value) return;
    final installPath = controller.text;
    do_install() {
      btnEnabled.value = false;
      cancelEnabled.value = false;
      showProgress.value = true;
      String args = '';
      if (startmenu.value) args += ' startmenu';
      if (desktopicon.value) args += ' desktopicon';
      if (printer.value) args += ' printer';
      if (vigemBus.value) args += ' vigembus';
      bind.installInstallMe(options: args, path: installPath);
    }

    btnEnabled.value = false;
    try {
      final confirmed =
          await confirmInstallDirectory(this.context, targetPath: installPath);
      if (!mounted || !confirmed) return;
      do_install();
    } finally {
      if (mounted && !showProgress.value) btnEnabled.value = true;
    }
  }

  void selectInstallPath() async {
    String? install_path = await FilePicker.platform
        .getDirectoryPath(initialDirectory: controller.text);
    if (install_path != null) {
      controller.text = join(install_path, await bind.mainGetAppName());
    }
  }
}
