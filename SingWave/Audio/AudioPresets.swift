import Foundation
import AVFoundation

struct EQPreset: Identifiable {
    let id: Int
    let name: String
    let bands: [Double]
    let reverbPreset: Int?
    let reverbMix: Double?
}

let micEQPresets: [EQPreset] = [
    EQPreset(id: 0, name: "原声", bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], reverbPreset: nil, reverbMix: nil),
    EQPreset(id: 1, name: "甜美人声", bands: [-2, -1, 0, 1, 2, 3, 4, 4, 3, 2], reverbPreset: 3, reverbMix: 24),
    EQPreset(id: 2, name: "磁性低音", bands: [4, 4, 3, 1, 0, -1, 1, 2, 1, 0], reverbPreset: 1, reverbMix: 20),
    EQPreset(id: 3, name: "KTV 包厢", bands: [3, 2, 0, -1, 1, 2, 3, 3, 2, 1], reverbPreset: 4, reverbMix: 32),
    EQPreset(id: 4, name: "清澈透亮", bands: [0, 0, -1, -1, 0, 2, 3, 4, 4, 3], reverbPreset: 1, reverbMix: 22),
    EQPreset(id: 5, name: "摇滚现场", bands: [4, 3, 2, 0, -1, 1, 2, 3, 4, 4], reverbPreset: 3, reverbMix: 18)
]

let musicEQPresets: [EQPreset] = [
    EQPreset(id: 0, name: "原声", bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], reverbPreset: nil, reverbMix: nil),
    EQPreset(id: 1, name: "流行", bands: [2, 1, 0, -1, 1, 3, 3, 2, 2, 1], reverbPreset: nil, reverbMix: nil),
    EQPreset(id: 2, name: "摇滚", bands: [4, 3, 2, 0, -1, 1, 2, 3, 4, 4], reverbPreset: nil, reverbMix: nil),
    EQPreset(id: 3, name: "古典大厅", bands: [2, 1, 0, 0, 1, 1, 2, 3, 2, 2], reverbPreset: nil, reverbMix: nil),
    EQPreset(id: 4, name: "重低音", bands: [5, 4, 3, 1, 0, -1, -1, 0, 1, 1], reverbPreset: nil, reverbMix: nil)
]

struct ReverbPresetOption: Identifiable {
    let id: Int
    let name: String
    let preset: AVAudioUnitReverbPreset
    let defaultMix: Float
}

let reverbPresetItems: [ReverbPresetOption] = [
    ReverbPresetOption(id: 0, name: "关闭", preset: .smallRoom, defaultMix: 0),
    ReverbPresetOption(id: 1, name: "小房间", preset: .smallRoom, defaultMix: 20),
    ReverbPresetOption(id: 2, name: "录音棚", preset: .mediumRoom, defaultMix: 26),
    ReverbPresetOption(id: 3, name: "KTV 包厢", preset: .largeRoom, defaultMix: 32),
    ReverbPresetOption(id: 4, name: "音乐厅", preset: .largeHall, defaultMix: 38),
    ReverbPresetOption(id: 5, name: "教堂混响", preset: .cathedral, defaultMix: 45)
]
