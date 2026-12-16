package main

import (
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
)

// 每次配对单独保存最后接受的名单。设置可能回退，不能用它给自己续期。
// 保留授权编号，以便从更早的关闭设置恢复时仍能撤销中间开启过的授权。
type meshRecord struct {
	MainID  string
	SID     string
	Version int64
	Sum     string
	Open    bool
	Grant   string
}

func meshRecordPath(c ConfigData) string {
	key := sha256.Sum256([]byte(c.MainID + "\x00" + c.BoundSID))
	return filepath.Join(stateDir(), fmt.Sprintf("mesh-%x.json", key))
}

func currentMeshRecord(c ConfigData) meshRecord {
	return meshRecord{c.MainID, c.BoundSID, c.GroupVer, groupSum(c.Group, c.Mesh, c.MeshGrant, ""), c.Mesh, c.MeshGrant}
}

// 单独标记已经启用过版本记录的配对，避免文件丢失后把迟到的旧名单当首次同步。
func meshMarker(c ConfigData) string {
	return "mesh-record " + filepath.Base(meshRecordPath(c))
}

func readMeshRecord(c ConfigData) (meshRecord, error) {
	b, err := os.ReadFile(meshRecordPath(c))
	if errors.Is(err, os.ErrNotExist) {
		m, readErr := revoked()
		if readErr == nil && !m[meshMarker(c)] {
			return meshRecord{}, nil
		}
	}
	var r meshRecord
	if err != nil || json.Unmarshal(b, &r) != nil || r.MainID != c.MainID || r.SID != c.BoundSID || r.Version < 0 || len(r.Sum) != 16 || r.Open != (r.Grant != "") {
		return meshRecord{}, errors.New("无法核对互派名单，已暂停互派。请检查磁盘，仍未恢复时重新配对")
	}
	return r, nil
}

func saveMeshRecord(c ConfigData) error {
	b, err := json.Marshal(currentMeshRecord(c))
	if err != nil {
		return err
	}
	if err := writeFileDurable(meshRecordPath(c), b, 0600); err != nil {
		return err
	}
	return addRevoked(meshMarker(c))
}

func meshConfirmed(c ConfigData) bool {
	r, err := readMeshRecord(c)
	return err == nil && r == currentMeshRecord(c)
}

func meshOutOfSync(c ConfigData) bool {
	r, err := readMeshRecord(c)
	return err != nil || (r.Sum != "" && r != currentMeshRecord(c))
}
