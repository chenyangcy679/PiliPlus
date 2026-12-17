import 'package:fixnum/fixnum.dart';

import 'package:PiliPlus/grpc/bilibili/app/playurl/v1.pb.dart' as pb;
import 'package:PiliPlus/grpc/grpc_req.dart';
import 'package:PiliPlus/grpc/url.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/video/play/url.dart' as m;

/// App 端 gRPC playurl 客户端（4K 解锁核心）
///
/// 为什么需要它：
///  - PiliPlus 默认走 Web playurl（/x/player/wbi/playurl），服务端对普通账号
///    只下发低画质流，4K(id=120) 不在 dash.video 里 -> UI 置灰。
///  - 官方 App 走 gRPC PlayView（bilibili.app.playurl.v1.PlayURL/PlayView），
///    配合 identify_v1 鉴权，服务端会把 4K 流一起下发。
///  - 原 bilibilihz 插件 hook 官方 App 的 isValidVip 让 UI 以为账号是大会员，
///    本质就是放开客户端本地的画质限制；这里在 Dart 层直接等价实现。
///
/// 鉴权：GrpcReq.request -> Request().post(appBaseUrl + url, ResponseType.bytes)，
/// 由 account_manager 拦截器自动注入 account.grpcHeaders（含 identify_v1、
/// x-bili-device-bin、x-bili-metadata-bin），与官方抓包一致，无需额外处理。
abstract final class GrpcPlayUrl {
  /// [qn] 期望画质，传 120 请求 4K，传 127 请求 8K
  /// [fnval] 4048 = DASH + 1080P60 + 4K + HDR + 杜比视界 全开
  static Future<LoadingState<m.PlayUrlModel>> playView({
    required int aid,
    required int cid,
    int qn = 120,
    int fnval = 4048,
  }) async {
    final req = pb.PlayViewReq(
      aid: Int64(aid),
      cid: Int64(cid),
      qn: Int64(qn),
      fnver: 0,
      fnval: fnval,
      forceHost: 2, // 强制 https
      fourk: true, // 关键：请求 4K
      spmid: 'main.ugc-video-detail.0.0.show',
      fromSpmid: 'main.ugc-video-detail.0.0.show',
    );

    final res = await GrpcReq.request(
      GrpcUrl.playView,
      req,
      pb.PlayViewReply.fromBuffer,
    );
    return switch (res) {
      Success(:final response) => Success(_toPlayUrlModel(response)),
      Error(:final errMsg, :final code) => Error(errMsg, code: code),
    };
  }

  /// 把 gRPC PlayViewReply 映射成 PiliPlus 现有的 PlayUrlModel，
  /// UI / 播放器逻辑一行都不用改。
  static m.PlayUrlModel _toPlayUrlModel(pb.PlayViewReply r) {
    final vi = r.videoInfo;
    final acceptQuality = <int>[];
    final supportFormats = <m.FormatItem>[];
    final videoItems = <m.VideoItem>[];

    for (final s in vi.streamList) {
      final info = s.streamInfo;
      final q = info.quality;

      final fi = m.FormatItem(
        quality: q,
        format: info.format.isNotEmpty ? info.format : 'hdsl${q}',
        newDesc: info.newDescription.isNotEmpty
            ? info.newDescription
            : info.description,
        displayDesc: info.displayDesc.isNotEmpty
            ? info.displayDesc
            : info.newDescription,
      );
      if (!acceptQuality.contains(q)) acceptQuality.add(q);
      supportFormats.add(fi);

      final dv = s.dashVideo;
      if (dv.hasBaseUrl() && dv.baseUrl.isNotEmpty) {
        videoItems.add(m.VideoItem(
          id: q,
          baseUrl: dv.baseUrl,
          backupUrl: dv.backupUrl.isEmpty ? null : dv.backupUrl.toList(),
          bandWidth: dv.bandwidth,
          mimeType: 'video/mp4',
          codecs: _codecsOf(dv.codecid),
          width: dv.width,
          height: dv.height,
          frameRate: dv.frameRate,
          codecid: dv.codecid,
          quality: m.VideoQuality.fromFormat(q, [fi]),
        ));
      }
    }
    // dash.video.first 必须是最高画质；availableQa 取自这里，决定 UI 灰度
    videoItems.sort((a, b) => b.id.compareTo(a.id));
    acceptQuality.sort((a, b) => b.compareTo(a));

    final audioItems = <m.AudioItem>[];
    for (final a in vi.dashAudio) {
      if (!a.hasBaseUrl() || a.baseUrl.isEmpty) continue;
      audioItems.add(m.AudioItem.fromJson(<String, dynamic>{
        'id': a.id,
        'baseUrl': a.baseUrl,
        'backup_url': a.backupUrl.isEmpty ? null : a.backupUrl.toList(),
        'bandwidth': a.bandwidth,
        'codecid': a.codecid,
      }));
    }

    final dash = m.Dash(
      duration: vi.timelength.toInt() ~/ 1000,
      minBufferTime: 0.0,
      video: videoItems.isEmpty ? null : videoItems,
      audio: audioItems.isEmpty ? null : audioItems,
    );

    return m.PlayUrlModel(
      quality: vi.quality,
      timeLength: vi.timelength.toInt(),
      acceptQuality: acceptQuality,
      supportFormats: supportFormats,
      videoCodecid: vi.videoCodecid,
      dash: dash,
    );
  }

  /// codecid -> codecs 字符串，供 VideoUtils.selectCodec 匹配
  static String _codecsOf(int codecid) => switch (codecid) {
        2 || 3 => 'hvc1.1.6.L120.90',
        4 || 5 => 'av01.0.08M.08',
        _ => 'avc1.640032',
      };
}
