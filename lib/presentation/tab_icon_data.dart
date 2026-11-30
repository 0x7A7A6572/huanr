// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// 底栏 tab 图标数据（fitness_app 模板），每项持有自己的动画控制器。
class TabIconData {
  TabIconData({
    this.index = 0,
    this.imagePath = '',
    this.selectedImagePath = '',
    this.isSelected = false,
    this.animationController,
  });

  String imagePath;
  String selectedImagePath;
  bool isSelected;
  int index;
  AnimationController? animationController;
}
